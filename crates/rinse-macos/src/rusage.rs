//! `proc_pid_rusage(RUSAGE_INFO_V4)` 的绑定：物理内存足迹与磁盘 I/O 累计字节。
//!
//! 口径说明：`ri_phys_footprint` 是活动监视器「内存」列的口径（独占匿名页、可清除脏页与
//! 被压缩页之和），比 `thread_info` 的 `pti_resident_size`（RSS）更能代表进程真实占用。
//! RSS 会把共享库在每个进程里各算一遍，不适合作为释放预估。
//!
//! 权限边界：对 root 属主或受 SIP 保护的系统进程，`proc_pid_rusage` 可能返回 `EPERM`；
//! 调用方必须降级到 RSS 并标注口径，绝不静默填 0。

use std::ffi::c_int;

/// `RUSAGE_INFO_V4` 的 flavor 常量（`<sys/resource.h>`）。
const RUSAGE_INFO_V4: c_int = 4;

/// `struct rusage_info_v4` 的完整布局。
///
/// 内核按 flavor 写入**整个结构体**，缓冲区必须与头文件等大：字段少一个就是栈溢出。
/// 这里只读取前段的足迹与磁盘 I/O，其余字段按 SDK 定义照样保留。
#[repr(C)]
#[derive(Clone, Copy)]
pub(crate) struct RusageInfoV4 {
    ri_uuid: [u8; 16],
    ri_user_time: u64,
    ri_system_time: u64,
    ri_pkg_idle_wkups: u64,
    ri_interrupt_wkups: u64,
    ri_pageins: u64,
    ri_wired_size: u64,
    ri_resident_size: u64,
    ri_phys_footprint: u64,
    ri_proc_start_abstime: u64,
    ri_proc_exit_abstime: u64,
    ri_child_user_time: u64,
    ri_child_system_time: u64,
    ri_child_pkg_idle_wkups: u64,
    ri_child_interrupt_wkups: u64,
    ri_child_pageins: u64,
    ri_child_elapsed_abstime: u64,
    ri_diskio_bytesread: u64,
    ri_diskio_byteswritten: u64,
    ri_cpu_time_qos_default: u64,
    ri_cpu_time_qos_maintenance: u64,
    ri_cpu_time_qos_background: u64,
    ri_cpu_time_qos_utility: u64,
    ri_cpu_time_qos_legacy: u64,
    ri_cpu_time_qos_user_initiated: u64,
    ri_cpu_time_qos_user_interactive: u64,
    ri_billed_system_time: u64,
    ri_serviced_system_time: u64,
    ri_logical_writes: u64,
    ri_lifetime_max_phys_footprint: u64,
    ri_instructions: u64,
    ri_cycles: u64,
    ri_billed_energy: u64,
    ri_serviced_energy: u64,
    ri_interval_max_phys_footprint: u64,
    ri_runnable_time: u64,
}

unsafe extern "C" {
    fn proc_pid_rusage(pid: c_int, flavor: c_int, buffer: *mut std::ffi::c_void) -> c_int;
}

/// 一次 `rusage` 读取的结果。
#[derive(Debug, Clone, Copy)]
pub(crate) struct RusageSample {
    /// 物理内存足迹（字节），大于 0 才有意义。
    pub footprint_bytes: u64,
    /// 累计读盘字节。
    pub disk_read_bytes: u64,
    /// 累计写盘字节。
    pub disk_written_bytes: u64,
}

/// 读一个进程的 `rusage`；失败（如 `EPERM`）时返回 `None`，由调用方降级。
#[must_use]
pub(crate) fn read(pid: i32) -> Option<RusageSample> {
    let mut info = std::mem::MaybeUninit::<RusageInfoV4>::zeroed();
    // SAFETY: `info` 的布局与大小与内核 `struct rusage_info_v4` 一致（见命名与尺寸测试），
    // 内核只会在这块可写内存里按该结构体写入。
    let rc = unsafe { proc_pid_rusage(pid, RUSAGE_INFO_V4, info.as_mut_ptr().cast()) };
    if rc != 0 {
        return None;
    }
    // SAFETY: 返回码为 0 表示内核已把整个结构体写满。
    let info = unsafe { info.assume_init() };
    if info.ri_phys_footprint == 0 {
        return None;
    }
    Some(RusageSample {
        footprint_bytes: info.ri_phys_footprint,
        disk_read_bytes: info.ri_diskio_bytesread,
        disk_written_bytes: info.ri_diskio_byteswritten,
    })
}

#[cfg(test)]
mod tests {
    use std::mem::size_of;

    use super::*;

    #[test]
    fn struct_layout_matches_the_kernel_definition() {
        // SDK: 16 字节 UUID + 35 个 u64 = 296 字节。
        assert_eq!(size_of::<RusageInfoV4>(), 296);
    }

    #[test]
    fn current_process_has_a_positive_physical_footprint() {
        let pid = i32::try_from(std::process::id()).expect("PID 必须能放进 i32");
        let sample = read(pid).expect("对自己调用 proc_pid_rusage 不应失败");
        assert!(
            sample.footprint_bytes > 0,
            "当前进程的物理足迹必须大于 0，实际 {}",
            sample.footprint_bytes
        );
    }
}
