//! 系统读数采集：CPU（Mach tick）、内存（`host_statistics64` 页计数 + 内核压力等级）、
//! 磁盘（`statfs` + CoreFoundation 的 important-usage 可用量）、swap（`sysctl`）、FDA 探测。
//!
//! 口径见 `docs/phase1-system-scan-analysis.md`；所有百分比换算都在
//! `rinse-core` 的纯函数里，这里只负责把系统给的**原始计数**变成字节数。
//!
//! 全部只读：这里没有任何写盘、杀进程或改配置的动作。

use std::ffi::CString;
use std::io;
use std::path::Path;
use std::time::Duration;

use rinse_core::{
    CpuStat, DiskStat, FdaState, MemoryReport, MemoryStat, PressureLevel, StatusReport,
};

use crate::volume::important_available_bytes;
use crate::{PlatformError, cpu};

/// 磁盘统计用的挂载点。
const ROOT_MOUNT: &str = "/";

/// 采集 `rinse status` 所需的全部状态（不采样 CPU，因此是瞬时的）。
///
/// `cpu` 为 `None`：CPU 需要两次采样，调用方应改用 [`status_with_cpu`]。
pub fn status_for(home: &Path) -> Result<StatusReport, PlatformError> {
    status_impl(home, None)
}

/// 同 [`status_for`]，但阻塞 `window`（最少 500 ms）采一次 CPU。
///
/// 这是 CLI `rinse status` 的路径；GUI 的 1 Hz 循环应该自己持有
/// [`cpu::CpuSampler`]，而不是反复阻塞。
pub fn status_with_cpu(home: &Path, window: Duration) -> Result<StatusReport, PlatformError> {
    let usage = cpu::cpu_snapshot(window)?;
    status_impl(home, Some(usage))
}

fn status_impl(home: &Path, cpu: Option<CpuStat>) -> Result<StatusReport, PlatformError> {
    let disk = disk_stat()?;
    let memory = memory_stat()?;
    let full_disk_access = full_disk_access(home);
    Ok(StatusReport::new(
        home.to_path_buf(),
        cpu,
        disk,
        memory,
        full_disk_access,
    ))
}

/// 采集 `rinse drain` 的内存报告（不含系统级释放动作，`notes` 会说明这一点）。
pub fn memory_report() -> Result<MemoryReport, PlatformError> {
    Ok(MemoryReport::new(memory_stat()?))
}

/// 磁盘容量：`statfs("/")` + CoreFoundation 的 important-usage 可用量。
///
/// 口径：
/// - `total_bytes = f_blocks * f_bsize`（APFS 容器总量，与 Finder/`diskutil` 一致）；
/// - `available_bytes = f_bavail * f_bsize`（**普通用户可用**块数）；
/// - `important_available_bytes` 由 CoreFoundation 提供，把可清除空间算进来；
///   读不到时退回 `available_bytes`（此时可清除 = 0，绝不编造）；
/// - `volume` 填挂载点，不做名称美化。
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
    let total_bytes = raw.f_blocks.saturating_mul(block_size);
    let available_bytes = raw.f_bavail.saturating_mul(block_size);
    let important = important_available_bytes(Path::new(ROOT_MOUNT)).unwrap_or(available_bytes);
    Ok(DiskStat::new(
        total_bytes,
        available_bytes,
        important,
        c_char_array_to_string(&raw.f_mntonname),
    ))
}

/// 内存构成 + swap + 内核压力等级。
fn memory_stat() -> Result<MemoryStat, PlatformError> {
    let stats = vm_statistics()?;
    let page_size = page_size();
    let page_bytes = |pages: u32| u64::from(pages).saturating_mul(page_size);

    let total_bytes = sysctl_u64("hw.memsize")?;
    // App 内存 = 匿名页 − 可清除页（活动监视器的「App 内存」）。
    let app_bytes = page_bytes(
        stats
            .internal_page_count
            .saturating_sub(stats.purgeable_count),
    );
    let wired_bytes = page_bytes(stats.wire_count);
    let compressed_bytes = page_bytes(stats.compressor_page_count);
    let file_cache_bytes = page_bytes(stats.external_page_count);
    let (swap_total_bytes, swap_used_bytes) = swap_usage()?;

    Ok(MemoryStat::new(
        total_bytes,
        app_bytes,
        wired_bytes,
        compressed_bytes,
        file_cache_bytes,
        swap_total_bytes,
        swap_used_bytes,
    )
    .with_pressure(pressure_level()))
}

/// `host_statistics64(HOST_VM_INFO64)`。
#[allow(deprecated)] // mach_host_self 被标记 deprecated，但它就是 host_statistics64 要的端口。
fn vm_statistics() -> Result<libc::vm_statistics64, PlatformError> {
    let mut stats: libc::vm_statistics64 = {
        // SAFETY: vm_statistics64 是 POD，全零初始化合法。
        unsafe { std::mem::zeroed() }
    };
    let mut count = libc::HOST_VM_INFO64_COUNT;
    // SAFETY: `stats` 是 host_statistics64 期望的 vm_statistics64 结构体；`count` 用内核
    // 约定的常量，调用后由内核回写实际数量。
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
    Ok(stats)
}

/// 内核内存压力等级：`kern.memorystatus_vm_pressure_level`（1 正常 / 2 警告 / 4 危急）。
///
/// 读不到就是 `Unknown`，**不用**自算公式冒充——这正是分析稿 §2.3 的结论。
fn pressure_level() -> PressureLevel {
    match sysctl_i32("kern.memorystatus_vm_pressure_level") {
        Ok(level) => PressureLevel::from_kernel_level(level),
        Err(_) => PressureLevel::Unknown,
    }
}

/// 页大小；取不到时退化为 4096（仅影响字节数的绝对量级，不影响比例）。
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
    let mut value = 0_u64;
    let mut size = std::mem::size_of::<u64>();
    sysctlbyname_into(name, (&raw mut value).cast(), &mut size)?;
    if size != std::mem::size_of::<u64>() {
        return Err(PlatformError::Other(format!(
            "sysctlbyname({name}) 返回长度异常：{size}"
        )));
    }
    Ok(value)
}

/// 读取一个 `i32` 类型的 sysctl。
fn sysctl_i32(name: &str) -> Result<i32, PlatformError> {
    let mut value = 0_i32;
    let mut size = std::mem::size_of::<i32>();
    sysctlbyname_into(name, (&raw mut value).cast(), &mut size)?;
    if size != std::mem::size_of::<i32>() {
        return Err(PlatformError::Other(format!(
            "sysctlbyname({name}) 返回长度异常：{size}"
        )));
    }
    Ok(value)
}

/// `sysctlbyname` 的薄封装：把 C 字符串错误统一成 [`PlatformError`]。
fn sysctlbyname_into(
    name: &str,
    out: *mut std::ffi::c_void,
    size: &mut usize,
) -> Result<(), PlatformError> {
    let c_name = CString::new(name)
        .map_err(|_| PlatformError::Other(format!("sysctl 名包含 NUL 字节：{name}")))?;
    // SAFETY: `c_name` 是合法 C 字符串；`out` / `size` 由调用方保证指向足够大的可写内存。
    let rc = unsafe { libc::sysctlbyname(c_name.as_ptr(), out, size, std::ptr::null_mut(), 0) };
    if rc != 0 {
        return Err(PlatformError::Other(format!(
            "sysctlbyname({name}) 失败：{}",
            io::Error::last_os_error()
        )));
    }
    Ok(())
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
