//! 系统状态采集：磁盘（`statfs`）、内存（`host_statistics64`）、swap（`sysctl vm.swapusage`）、
//! 完全磁盘访问（FDA）探测。
//!
//! 全部只读：这里没有任何写盘或杀进程动作。

use std::ffi::CString;
use std::io;
use std::path::Path;

use rinse_core::{DiskStat, FdaState, MemoryReport, MemoryStat, StatusReport};

use crate::PlatformError;

/// 磁盘统计用的挂载点。
const ROOT_MOUNT: &str = "/";

/// 采集 `rinse status` 所需的全部状态。
pub fn status_for(home: &Path) -> Result<StatusReport, PlatformError> {
    let disk = disk_stat()?;
    let memory = memory_stat()?;
    let full_disk_access = full_disk_access(home);
    Ok(StatusReport::new(
        home.to_path_buf(),
        disk,
        memory,
        full_disk_access,
    ))
}

/// 采集 `rinse drain` 的内存报告（不含系统级释放动作，`notes` 会说明这一点）。
pub fn memory_report() -> Result<MemoryReport, PlatformError> {
    Ok(MemoryReport::new(memory_stat()?))
}

/// `statfs("/")`（只读）。
///
/// 口径：
/// - `total_bytes = f_blocks * f_bsize`（卷的总块数）；
/// - `free_bytes = f_bavail * f_bsize`（**普通用户可用**块数，不含 root 保留块），
///   因此 `free_bytes <= total_bytes` 恒成立，且比 `f_bfree` 更接近 Finder 显示；
/// - `volume` 填挂载点（APFS 上根卷就是 `/`），不做名称美化。
fn disk_stat() -> Result<DiskStat, PlatformError> {
    // SAFETY: statfs 是 POD，全零初始化合法；`CString` 为 NUL 结尾合法路径。
    let mut raw: libc::statfs = unsafe { std::mem::zeroed() };
    let c_root = CString::new(ROOT_MOUNT)
        .map_err(|_| PlatformError::Other("挂载点包含 NUL 字节".to_owned()))?;
    // SAFETY: `c_root` 指向合法的 NUL 结尾字符串，`raw` 是可写的 statfs 结构体。
    let rc = unsafe { libc::statfs(c_root.as_ptr(), &mut raw) };
    if rc != 0 {
        return Err(PlatformError::Io {
            path: Path::new(ROOT_MOUNT).to_path_buf(),
            source: io::Error::last_os_error(),
        });
    }

    let block_size = u64::from(raw.f_bsize);
    Ok(DiskStat {
        total_bytes: raw.f_blocks.saturating_mul(block_size),
        free_bytes: raw.f_bavail.saturating_mul(block_size),
        volume: c_char_array_to_string(&raw.f_mntonname),
    })
}

/// 内存与 swap 汇总。`pressure` 由 `MemoryStat::new` 按空闲率与 swap 使用率推导。
fn memory_stat() -> Result<MemoryStat, PlatformError> {
    let total_bytes = sysctl_u64("hw.memsize")?;
    let free_percent = vm_free_percent(total_bytes)?;
    let (swap_total_bytes, swap_used_bytes) = swap_usage()?;
    Ok(MemoryStat::new(
        total_bytes,
        free_percent,
        swap_total_bytes,
        swap_used_bytes,
    ))
}

/// 可用内存百分比。
///
/// 口径：`(free + inactive + speculative) / 总页数`。
/// - `inactive` 页可被内核立即回收，Activity Monitor 也把它算进「可再次使用」；
/// - `speculative` 是预读缓存，命中即释放，量级很小但计入更贴近真实可用；
/// - `wired` / `active` / `compressor` 不算可用，因此这个百分比偏保守。
///
/// 页大小取 `sysconf(_SC_PAGESIZE)`（Apple Silicon 上是 16384 字节）。
// libc 的 `mach_host_self` 被标记为 deprecated、建议改用 mach2 crate；本项目只依赖 libc，
// 这个端口就是 `host_statistics64` 需要的 host 端口，行为等价。
#[allow(deprecated)]
fn vm_free_percent(total_bytes: u64) -> Result<f64, PlatformError> {
    let mut stats: libc::vm_statistics64 = {
        // SAFETY: vm_statistics64 是 POD，全零初始化合法。
        unsafe { std::mem::zeroed() }
    };
    let mut count = libc::HOST_VM_INFO64_COUNT;
    // SAFETY: `mach_host_self()` 返回本进程的 host 端口；`stats` 是 host_statistics64
    // 期望的 vm_statistics64 结构体；`count` 用内核约定的常量，调用后由内核回写实际数量。
    let kr = unsafe {
        libc::host_statistics64(
            libc::mach_host_self(),
            libc::HOST_VM_INFO64,
            (&raw mut stats).cast(),
            &mut count,
        )
    };
    if kr != libc::KERN_SUCCESS {
        return Err(PlatformError::Other(format!(
            "host_statistics64(HOST_VM_INFO64) 失败：kern_return_t = {kr}"
        )));
    }

    let page_size = page_size();
    let total_pages = total_bytes / page_size;
    if total_pages == 0 {
        return Ok(0.0);
    }
    let available_pages = u64::from(stats.free_count)
        .saturating_add(u64::from(stats.inactive_count))
        .saturating_add(u64::from(stats.speculative_count));
    let percent = available_pages as f64 * 100.0 / total_pages as f64;
    Ok(percent.clamp(0.0, 100.0))
}

/// 页大小；取不到时退化为 4096（仅影响百分比的可读性，不影响其他字段）。
fn page_size() -> u64 {
    // SAFETY: sysconf 只读系统常量，不写任何内存。
    let size = unsafe { libc::sysconf(libc::_SC_PAGESIZE) };
    u64::try_from(size)
        .ok()
        .filter(|value| *value > 0)
        .unwrap_or(4096)
}

/// `sysctl vm.swapusage`。
///
/// 注意：`sysctlbyname("vm.swapusage")` 返回的是**二进制 `struct xsw_usage`**
/// （3 × `u64` + page size + encrypted 标志，本机 32 字节），
/// `sysctl(8)` 命令里的 `total = 9216.00M  used = ...` 是它格式化后的展示形式。
/// 这里直接读结构体，避免解析文本。
fn swap_usage() -> Result<(u64, u64), PlatformError> {
    let c_name = CString::new("vm.swapusage")
        .map_err(|_| PlatformError::Other("sysctl 名包含 NUL 字节".to_owned()))?;
    // SAFETY: xsw_usage 是 POD，全零初始化合法。
    let mut usage: libc::xsw_usage = unsafe { std::mem::zeroed() };
    let mut size = std::mem::size_of::<libc::xsw_usage>();
    // SAFETY: `c_name` 是合法 C 字符串；`usage` 是可写的 xsw_usage 结构体，`size` 为其字节数。
    let rc = unsafe {
        libc::sysctlbyname(
            c_name.as_ptr(),
            (&raw mut usage).cast(),
            &mut size,
            std::ptr::null_mut(),
            0,
        )
    };
    if rc != 0 {
        return Err(PlatformError::Other(format!(
            "sysctlbyname(vm.swapusage) 失败：{}",
            io::Error::last_os_error()
        )));
    }
    if size != std::mem::size_of::<libc::xsw_usage>() {
        return Err(PlatformError::Other(format!(
            "sysctlbyname(vm.swapusage) 返回长度异常：{size}"
        )));
    }
    Ok((usage.xsu_total, usage.xsu_used))
}

/// 读取一个 `u64` 类型的 sysctl。
fn sysctl_u64(name: &str) -> Result<u64, PlatformError> {
    let c_name = CString::new(name)
        .map_err(|_| PlatformError::Other(format!("sysctl 名包含 NUL 字节：{name}")))?;
    let mut value = 0_u64;
    let mut size = std::mem::size_of::<u64>();
    // SAFETY: `c_name` 是合法 C 字符串；`value` 是可写 u64，`size` 为 8。
    let rc = unsafe {
        libc::sysctlbyname(
            c_name.as_ptr(),
            (&raw mut value).cast(),
            &mut size,
            std::ptr::null_mut(),
            0,
        )
    };
    if rc != 0 {
        return Err(PlatformError::Other(format!(
            "sysctlbyname({name}) 失败：{}",
            io::Error::last_os_error()
        )));
    }
    if size != std::mem::size_of::<u64>() {
        return Err(PlatformError::Other(format!(
            "sysctlbyname({name}) 返回长度异常：{size}"
        )));
    }
    Ok(value)
}

/// 完全磁盘访问（FDA）探测。
///
/// 没有 FDA 时读取 `~/Library/Mail` 会得到 `EPERM`（`Operation not permitted`），
/// 因此用 `read_dir` 代替 `exists()`（后者会把权限错误也吞成 `false`）：
/// 1. `~/Library/Mail` 能列出 → `Granted`；权限错误 → `Denied`；不存在 → 看下一条；
/// 2. `~/Library/Safari` 同上；
/// 3. 两个目录都不存在 → `Unknown`（无从判断，不谎报 Granted）。
///
/// 单独暴露给同 crate 的 `uninstall` 模块：`spin` 需要在「候选 0 B」时判断
/// 这是真为空还是没权限，但不该为此去采磁盘/内存统计。
pub(crate) fn full_disk_access(home: &Path) -> FdaState {
    for relative in ["Library/Mail", "Library/Safari"] {
        let path = home.join(relative);
        match std::fs::read_dir(&path) {
            Ok(_) => return FdaState::Granted,
            Err(err) if err.kind() == io::ErrorKind::NotFound => continue,
            Err(_) => return FdaState::Denied,
        }
    }
    FdaState::Unknown
}

fn c_char_array_to_string(raw: &[libc::c_char]) -> String {
    let bytes: Vec<u8> = raw
        .iter()
        .map(|value| *value as u8)
        .take_while(|byte| *byte != 0)
        .collect();
    String::from_utf8_lossy(&bytes).into_owned()
}
