//! CPU 负载采集：`host_statistics(HOST_CPU_LOAD_INFO)` 的累计 tick。
//!
//! 为什么不用 `sysctl kern.cp_time`：**macOS 27 上这个 OID 已经不存在**
//! （`sysctl: unknown oid 'kern.cp_time'`），只有 Mach 接口还能拿到 tick。
//!
//! 口径（见 `docs/phase1-system-scan-analysis.md` §D1）：
//! - tick 是累计值、`u32`、100 Hz/核，10 核满载约 1000 ticks/s，即 **约 49.7 天回绕一次**，
//!   差分一律在 [`rinse_core::CpuStat::between`] 里用 `wrapping_sub` 做；
//! - 窗口至少 [`MIN_WINDOW`]（250 ms 只有 250 ticks，量化误差 0.4%，不能用来报百分比）；
//! - 两次采样之间若墙钟差超过 3 倍窗口，视为睡眠/唤醒或进程被挂起，丢弃这一次。

use std::time::{Duration, Instant};

use rinse_core::{CpuStat, CpuTicks};

use crate::PlatformError;

/// 允许的最小采样窗口。低于这个值时量化误差会超过 0.2%。
pub const MIN_WINDOW: Duration = Duration::from_millis(500);

/// 窗口噪声阈值：实际间隔超过目标窗口 3 倍时丢弃样本（睡眠/唤醒）。
const STALE_FACTOR: u32 = 3;

/// 读一次累计 tick（只读）。
#[allow(deprecated)] // mach_host_self 被标记 deprecated，但它就是 host_statistics 要的端口。
pub fn cpu_ticks() -> Result<CpuTicks, PlatformError> {
    let mut load: libc::host_cpu_load_info = {
        // SAFETY: host_cpu_load_info 是 POD，全零初始化合法。
        unsafe { std::mem::zeroed() }
    };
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
        return Err(PlatformError::Other(format!(
            "host_statistics(HOST_CPU_LOAD_INFO) 失败：kern_return_t = {kr}"
        )));
    }
    if count != libc::HOST_CPU_LOAD_INFO_COUNT {
        return Err(PlatformError::Other(format!(
            "host_statistics(HOST_CPU_LOAD_INFO) 返回长度异常：{count}"
        )));
    }
    let at = |state: libc::c_int| load.cpu_ticks[state as usize];
    Ok(CpuTicks {
        user: at(libc::CPU_STATE_USER),
        system: at(libc::CPU_STATE_SYSTEM),
        idle: at(libc::CPU_STATE_IDLE),
        nice: at(libc::CPU_STATE_NICE),
    })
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
    if window < MIN_WINDOW {
        return Err(PlatformError::Other(format!(
            "CPU 采样窗口太短：{} ms（最少 {} ms）",
            window.as_millis(),
            MIN_WINDOW.as_millis()
        )));
    }
    let prev = cpu_ticks()?;
    let started = Instant::now();
    std::thread::sleep(window);
    let cur = cpu_ticks()?;
    let elapsed = started.elapsed();
    CpuStat::between(prev, cur, millis(elapsed), logical_cores()).ok_or_else(|| {
        PlatformError::Other(format!(
            "CPU 采样窗口内没有任何 tick 增长（{} ms），无法给出百分比",
            elapsed.as_millis()
        ))
    })
}

/// 增量采样器：每次 [`Self::sample`] 与上一次采样求差，适合 1 Hz 轮询。
///
/// 第一次调用返回 `Ok(None)`（没有上一份 tick，不能编造百分比）。
#[derive(Debug, Clone)]
pub struct CpuSampler {
    window: Duration,
    last: Option<(CpuTicks, Instant)>,
}

impl CpuSampler {
    /// `window` 是期望的采样间隔（用于判断样本是否过期），最小 [`MIN_WINDOW`]。
    #[must_use]
    pub fn new(window: Duration) -> Self {
        Self {
            window: window.max(MIN_WINDOW),
            last: None,
        }
    }

    /// 采一次。返回 `None` 表示：首次采样、窗口内没有 tick 增长、或间隔超过 3 倍窗口
    /// （睡眠/唤醒、进程被挂起）——这些情况都必须丢弃而不是硬算。
    pub fn sample(&mut self) -> Result<Option<CpuStat>, PlatformError> {
        let ticks = cpu_ticks()?;
        let now = Instant::now();
        let previous = self.last.replace((ticks, now));
        let Some((prev, prev_at)) = previous else {
            return Ok(None);
        };
        let elapsed = now.saturating_duration_since(prev_at);
        if elapsed > self.window * STALE_FACTOR {
            // 已经 self.last 更新成当前样本，下次就能正常出数。
            return Ok(None);
        }
        Ok(CpuStat::between(
            prev,
            ticks,
            millis(elapsed),
            logical_cores(),
        ))
    }
}

fn millis(duration: Duration) -> u64 {
    u64::try_from(duration.as_millis()).unwrap_or(u64::MAX)
}
