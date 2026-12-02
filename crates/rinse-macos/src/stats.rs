//! 系统读数采集：内存（`host_statistics64` 页计数 + 内核压力等级）、磁盘（`statfs` +
//! CoreFoundation 的 important-usage 可用量）、swap（`sysctl`）、FDA 探测。CPU 在 [`crate::cpu`]。
//!
//! 口径：内存「已用」= App + 联动 + 被压缩，磁盘「可用」含可清除空间，压力取内核等级；
//! 所有百分比换算都在 `rinse-core` 的纯函数里，这里只负责把系统给的**原始计数**变成字节数。
//!
//! 全部只读：这里没有任何写盘、杀进程或改配置的动作。

use std::ffi::CStr;
use std::io;
use std::path::{Path, PathBuf};
use std::time::Duration;

use rinse_core::{
    CpuStat, DiskIoStat, DiskStat, FdaState, MemoryReport, MemoryStat, NetworkStat, PressureLevel,
    StatusReport,
};

use crate::volume::important_available_bytes;
use crate::{PlatformError, cpu, disk_io, network, power, processes, sysctl, system_info};

/// 磁盘统计用的挂载点。
const ROOT_MOUNT: &str = "/";
/// 同一个挂载点的 C 字符串形式（`statfs` 用）。
const ROOT_MOUNT_C: &CStr = c"/";

/// 取不到页大小时的退路：只影响字节数的绝对量级，不影响比例。
const FALLBACK_PAGE_BYTES: u64 = 4096;

/// 采集 `rinse status` 所需的全部状态（不采样 CPU，因此是瞬时的）。
///
/// `cpu` 为 `None`：CPU 需要两次采样，调用方应改用 [`status_with_cpu`]。
pub fn status_for(home: &Path) -> Result<StatusReport, PlatformError> {
    status_report(home, None)
}

/// 同 [`status_for`]，但阻塞 `window`（最少 500 ms）采一次 CPU。
///
/// 这是 CLI `rinse status` 的路径；GUI 的 1 Hz 循环应该自己持有
/// [`cpu::CpuSampler`]，而不是反复阻塞。
pub fn status_with_cpu(home: &Path, window: Duration) -> Result<StatusReport, PlatformError> {
    let usage = cpu::cpu_snapshot(window)?;
    status_report(home, Some(usage))
}

fn status_report(home: &Path, cpu: Option<CpuStat>) -> Result<StatusReport, PlatformError> {
    let disk = disk_stat()?;
    let memory = memory_stat()?;
    let full_disk_access = full_disk_access(home);
    let mut report = StatusReport::new(home.to_path_buf(), cpu, disk, memory, full_disk_access);
    report.system = Some(system_info::system_info());
    report.network = Some(NetworkStat::between(None, network::network_totals(), 0));
    report.disk_io = Some(DiskIoStat::between(None, disk_io::disk_io_totals(), 0));
    report.power = power::power_stat();
    report.top_memory_processes = processes::top_memory_snapshot();
    Ok(report)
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
    // SAFETY: statfs 只含整数与定长数组，全零是合法初值。
    let mut raw: libc::statfs = unsafe { std::mem::zeroed() };
    // SAFETY: `ROOT_MOUNT_C` 是 NUL 结尾的 C 字符串，`raw` 是可写的 statfs 结构体。
    let rc = unsafe { libc::statfs(ROOT_MOUNT_C.as_ptr(), &mut raw) };
    if rc != 0 {
        return Err(PlatformError::Io {
            path: PathBuf::from(ROOT_MOUNT),
            source: io::Error::last_os_error(),
        });
    }

    let block_size = u64::from(raw.f_bsize);
    let available_bytes = raw.f_bavail.saturating_mul(block_size);
    let disk = DiskStat {
        total_bytes: raw.f_blocks.saturating_mul(block_size),
        available_bytes,
        important_available_bytes: important_available_bytes(Path::new(ROOT_MOUNT))
            .unwrap_or(available_bytes),
        volume: c_char_array_to_string(&raw.f_mntonname),
    };
    Ok(disk.normalized())
}

/// 内存构成 + swap + 内核压力等级。
fn memory_stat() -> Result<MemoryStat, PlatformError> {
    let stats = vm_statistics()?;
    let page_size = page_size();
    let page_bytes = |pages: u32| u64::from(pages).saturating_mul(page_size);
    // `vm.swapusage` 返回的是二进制 `struct xsw_usage`；`sysctl(8)` 打印的
    // `total = 9216.00M  used = ...` 只是它格式化后的样子，这里直接读结构体。
    let swap: libc::xsw_usage = sysctl::read(c"vm.swapusage")?;

    Ok(MemoryStat {
        total_bytes: sysctl::read(c"hw.memsize")?,
        // App 内存 = 匿名页 − 可清除页（活动监视器的「App 内存」）。
        app_bytes: page_bytes(
            stats
                .internal_page_count
                .saturating_sub(stats.purgeable_count),
        ),
        wired_bytes: page_bytes(stats.wire_count),
        compressed_bytes: page_bytes(stats.compressor_page_count),
        file_cache_bytes: page_bytes(stats.external_page_count),
        swap_total_bytes: swap.xsu_total,
        swap_used_bytes: swap.xsu_used,
        pressure: pressure_level(),
    })
}

/// `host_statistics64(HOST_VM_INFO64)`。
#[expect(
    deprecated,
    reason = "libc 把 mach_host_self 标为 deprecated 并建议改用 mach2，但 mach2 不提供 host_statistics64"
)]
fn vm_statistics() -> Result<libc::vm_statistics64, PlatformError> {
    // SAFETY: vm_statistics64 只含整数字段，全零是合法初值。
    let mut stats: libc::vm_statistics64 = unsafe { std::mem::zeroed() };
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
        return Err(PlatformError::Mach {
            call: "host_statistics64(HOST_VM_INFO64)",
            code: kr,
        });
    }
    Ok(stats)
}

/// 内核内存压力等级：`kern.memorystatus_vm_pressure_level`（1 正常 / 2 警告 / 4 危急）。
///
/// 读不到就是 `Unknown`，**不用**自算公式冒充：macOS 只按等级报告压力，没有百分比。
fn pressure_level() -> PressureLevel {
    sysctl::read::<i32>(c"kern.memorystatus_vm_pressure_level")
        .map_or(PressureLevel::Unknown, PressureLevel::from_kernel_level)
}

/// 页大小（字节）。
fn page_size() -> u64 {
    // SAFETY: sysconf 只读系统常量，不写任何内存。
    let size = unsafe { libc::sysconf(libc::_SC_PAGESIZE) };
    u64::try_from(size)
        .ok()
        .filter(|value| *value > 0)
        .unwrap_or(FALLBACK_PAGE_BYTES)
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
            Err(err) if err.kind() == io::ErrorKind::NotFound => {}
            Err(_) => return FdaState::Denied,
        }
    }
    FdaState::Unknown
}

/// `statfs.f_mntonname` 这类定长 C 字符数组 → `String`（到第一个 NUL 为止）。
fn c_char_array_to_string(raw: &[libc::c_char]) -> String {
    let bytes: Vec<u8> = raw
        .iter()
        .map(|value| value.cast_unsigned())
        .take_while(|byte| *byte != 0)
        .collect();
    String::from_utf8_lossy(&bytes).into_owned()
}
