//! CPU 负载采集：`host_statistics(HOST_CPU_LOAD_INFO)` 的累计 tick。
//!
//! 为什么不用 `sysctl kern.cp_time`：**macOS 27 上这个 OID 已经不存在**
//! （`sysctl: unknown oid 'kern.cp_time'`），只有 Mach 接口还能拿到 tick。
//!
//! 口径（见 `docs/phase1-system-scan-analysis.md` §D1）：
//! - tick 是累计值、`u32`、100 Hz/核，10 核满载约 1000 ticks/s，即 **约 49.7 天回绕一次**，
//!   差分一律在 [`rinse_core::CpuStat::between`] 里用 `wrapping_sub` 做；
//! - 窗口至少 [`MIN_WINDOW`]（250 ms 只有 250 ticks，量化误差 0.4%，不能用来报百分比）。
//!
//! # 内核对 `host_statistics` 限流
//!
//! 同一秒内调用次数过多时，内核不再返回新读数，而是返回上一份缓存（配额是系统范围的，
//! 别的进程也会消耗）。此时前后两次 tick 完全相同，差分为 0——这里把它当作
//! 「没有可用样本」报告（[`PlatformError::CpuTicksStalled`] 或 `None`），不会算成 0%。
//! 按 1 Hz 轮询远低于配额；需要更密的读数时不要靠缩短间隔，那只会读到缓存。
//! 复现方法：`scripts/probe-host-statistics-ratelimit.c`。
//!
//! 三种读法：
//! - [`cpu_snapshot`]：阻塞一个窗口再求差，CLI 的 `rinse status` 用；
//! - [`CpuSampler`]：与上一次读数求差，GUI 的 1 Hz 轮询用；
//! - [`per_core_usage`]：按核给出占用，用来验证「聚合百分比 = 各核平均」，也是排查
//!   「为什么 CPU 看起来不准」的工具（例如只有 2 个核在跑，平均自然只有 20%）。

mod per_core;
mod sampler;

use std::time::{Duration, Instant};

use rinse_core::{CpuStat, CpuTicks};

use crate::PlatformError;

pub use per_core::{CoreBusy, per_core_usage};
pub use sampler::CpuSampler;

/// 允许的最小采样窗口。低于这个值时量化误差会超过 0.2%。
pub const MIN_WINDOW: Duration = Duration::from_millis(500);

/// 错误文案里的调用名。
const HOST_CPU_LOAD_CALL: &str = "host_statistics(HOST_CPU_LOAD_INFO)";

/// 把内核的 `cpu_ticks` 数组解成具名的四态 tick。
///
/// 数组下标是内核 ABI（`mach/machine.h` 的 `CPU_STATE_*`）：
/// 0 = user，1 = system，2 = idle，3 = nice。
fn ticks_from_states(states: [u32; 4]) -> CpuTicks {
    let [user, system, idle, nice] = states;
    CpuTicks {
        user,
        system,
        idle,
        nice,
    }
}

/// 读一次累计 tick（只读）。
#[expect(
    deprecated,
    reason = "libc 把 mach_host_self 标为 deprecated 并建议改用 mach2，但 mach2 不提供 host_statistics"
)]
pub fn cpu_ticks() -> Result<CpuTicks, PlatformError> {
    // SAFETY: host_cpu_load_info 只含一个整数数组，全零是合法初值。
    let mut load: libc::host_cpu_load_info = unsafe { std::mem::zeroed() };
    let mut count = libc::HOST_CPU_LOAD_INFO_COUNT;
    // SAFETY: `mach_host_self()` 返回本进程的 host 端口；`load` 是 host_cpu_load_info，
    // `count` 用内核约定的常量，调用后由内核回写实际数量。
    let kr = unsafe {
        libc::host_statistics(
            libc::mach_host_self(),
            libc::HOST_CPU_LOAD_INFO,
            (&raw mut load).cast(),
            &mut count,
        )
    };
    if kr != libc::KERN_SUCCESS {
        return Err(PlatformError::Mach {
            call: HOST_CPU_LOAD_CALL,
            code: kr,
        });
    }
    if count != libc::HOST_CPU_LOAD_INFO_COUNT {
        return Err(PlatformError::MachCount {
            call: HOST_CPU_LOAD_CALL,
            actual: count,
        });
    }
    Ok(ticks_from_states(load.cpu_ticks))
}

/// 逻辑核数；取不到时返回 0（只影响展示，不影响百分比）。
#[must_use]
pub fn logical_cores() -> u32 {
    // SAFETY: sysconf 只读系统常量，不写任何内存。
    let cores = unsafe { libc::sysconf(libc::_SC_NPROCESSORS_ONLN) };
    u32::try_from(cores).unwrap_or(0)
}

/// 阻塞式采样：读一次 → 睡 `window` → 再读一次 → 求差。
///
/// CLI 的 `rinse status` 走这条路；GUI 的 1 Hz 循环用 [`CpuSampler`]。
pub fn cpu_snapshot(window: Duration) -> Result<CpuStat, PlatformError> {
    ensure_window(window)?;
    let prev = cpu_ticks()?;
    let started = Instant::now();
    std::thread::sleep(window);
    let cur = cpu_ticks()?;
    let elapsed_ms = millis(started.elapsed());
    CpuStat::between(prev, cur, elapsed_ms, logical_cores())
        .ok_or(PlatformError::CpuTicksStalled { elapsed_ms })
}

/// 阻塞式采样的窗口下限检查：短于 [`MIN_WINDOW`] 直接拒绝，而不是给出噪声很大的百分比。
fn ensure_window(window: Duration) -> Result<(), PlatformError> {
    if window < MIN_WINDOW {
        return Err(PlatformError::CpuWindowTooShort {
            window_ms: millis(window),
            min_ms: millis(MIN_WINDOW),
        });
    }
    Ok(())
}

/// 时长 → 毫秒，溢出时饱和。
fn millis(duration: Duration) -> u64 {
    u64::try_from(duration.as_millis()).unwrap_or(u64::MAX)
}
