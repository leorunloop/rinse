//! 按核 CPU 读数：`host_processor_info(PROCESSOR_CPU_LOAD_INFO)`。

use std::time::{Duration, Instant};

use rinse_core::{CpuStat, CpuTicks};

use super::{ensure_window, millis, ticks_from_states};
use crate::PlatformError;

/// 错误文案里的调用名。
const PROCESSOR_INFO_CALL: &str = "host_processor_info(PROCESSOR_CPU_LOAD_INFO)";

/// 单个核在采样窗口内的占用。
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct CoreBusy {
    /// 核序号，从 0 开始。
    pub index: u32,
    /// 用户态百分比（不含 nice）。
    pub user_percent: f64,
    /// 内核态百分比。
    pub system_percent: f64,
    /// 空闲百分比。
    pub idle_percent: f64,
    /// 低优先级（nice）用户态百分比。
    pub nice_percent: f64,
}

impl CoreBusy {
    /// 该核的占用率 = 100 − 空闲。
    #[must_use]
    pub fn busy_percent(&self) -> f64 {
        (self.user_percent + self.system_percent + self.nice_percent).clamp(0.0, 100.0)
    }
}

/// 按核采样：读两次 `host_processor_info` 求差，返回每个核的占用。
///
/// 用途有两个：
/// 1. 验证聚合值——`host_statistics(HOST_CPU_LOAD_INFO)` 给的是各核 tick 之和，
///    按核平均应与 [`super::cpu_snapshot`] 的结果一致（差几十毫秒的窗口错位属正常）；
/// 2. 解释「为什么 CPU 百分比只有 20%」——只有 2 个核吃满时，这两个核各约 100%，
///    其余核接近 0，10 核机器上的聚合值就是 20%，这不是算错。
pub fn per_core_usage(window: Duration) -> Result<Vec<CoreBusy>, PlatformError> {
    ensure_window(window)?;
    let before = read_processor_ticks()?;
    let started = Instant::now();
    std::thread::sleep(window);
    let after = read_processor_ticks()?;
    if before.len() != after.len() {
        return Err(PlatformError::CoreCountChanged {
            before: before.len(),
            after: after.len(),
        });
    }
    let window_ms = millis(started.elapsed());
    Ok(before
        .iter()
        .zip(&after)
        .zip(0_u32..)
        .map(|((prev, cur), index)| core_busy(index, *prev, *cur, window_ms))
        .collect())
}

/// 单核的四态占比。窗口内该核没有任何 tick 增长时四态都给 0，不编造占比。
pub(crate) fn core_busy(index: u32, prev: CpuTicks, cur: CpuTicks, window_ms: u64) -> CoreBusy {
    match CpuStat::between(prev, cur, window_ms, 1) {
        Some(stat) => CoreBusy {
            index,
            user_percent: stat.user_percent,
            system_percent: stat.system_percent,
            idle_percent: stat.idle_percent,
            nice_percent: stat.nice_percent,
        },
        None => CoreBusy {
            index,
            user_percent: 0.0,
            system_percent: 0.0,
            idle_percent: 0.0,
            nice_percent: 0.0,
        },
    }
}

/// 读一次每核累计 tick；内核分配的数组在这里立刻归还。
#[expect(
    deprecated,
    reason = "libc 把 mach_host_self / mach_task_self_ 标为 deprecated 并建议改用 mach2，但 mach2 不提供 host_processor_info"
)]
pub(crate) fn read_processor_ticks() -> Result<Vec<CpuTicks>, PlatformError> {
    let mut cores: libc::natural_t = 0;
    let mut info: libc::processor_info_array_t = std::ptr::null_mut();
    let mut count: libc::mach_msg_type_number_t = 0;
    // SAFETY: host_processor_info 按内核约定写出核数与属性数组；数组由内核分配，
    // 读完以后用 vm_deallocate 归还（见下）。
    let kr = unsafe {
        libc::host_processor_info(
            libc::mach_host_self(),
            libc::PROCESSOR_CPU_LOAD_INFO,
            &mut cores,
            &mut info,
            &mut count,
        )
    };
    if kr != libc::KERN_SUCCESS {
        return Err(PlatformError::Mach {
            call: PROCESSOR_INFO_CALL,
            code: kr,
        });
    }
    if info.is_null() {
        return Ok(Vec::new());
    }

    // SAFETY: 内核返回的是 `cores` 个 processor_cpu_load_info 连续排列的数组，在下面归还
    // 之前一直有效；这里只读，并立刻把 tick 拷贝出来。
    let loads = unsafe {
        std::slice::from_raw_parts(info.cast::<libc::processor_cpu_load_info>(), cores as usize)
    };
    let ticks = loads
        .iter()
        .map(|load| ticks_from_states(load.cpu_ticks))
        .collect();

    let bytes = (count as usize).saturating_mul(size_of::<libc::integer_t>());
    // 归还结果不检查：读数已经拷贝出来，归还失败时没有可做的补救，
    // 那块内核分配的内存会在进程退出时回收。
    // SAFETY: info/count 来自上面的 host_processor_info，成对释放一次；`loads` 之后不再使用。
    let _ = unsafe { libc::vm_deallocate(libc::mach_task_self_, info.addr(), bytes) };
    Ok(ticks)
}
