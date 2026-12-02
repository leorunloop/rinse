//! 增量 CPU 采样器：每次与上一次读数求差，适合 1 Hz 轮询。
//!
//! 状态机与「读系统 tick」分开：[`CpuSampler::observe`] 只吃传进来的 tick 与时刻，
//! 因此窗口规则可以用合成数据确定性地测试，不依赖真实时钟和机器负载。

use std::time::{Duration, Instant};

use rinse_core::{CpuStat, CpuTicks};

use super::per_core::{core_busy, read_processor_ticks};
use super::{MIN_WINDOW, cpu_ticks, logical_cores, millis};
use crate::PlatformError;

/// 实际间隔超过目标窗口这么多倍时丢弃样本：中间多半隔着睡眠/唤醒或进程被挂起。
const STALE_FACTOR: u32 = 3;

/// 增量采样器：每次 [`Self::sample`] 与上一次采样求差。
///
/// 第一次调用返回 `Ok(None)`（没有上一份 tick，不能编造百分比）。
#[derive(Debug, Clone)]
pub struct CpuSampler {
    window: Duration,
    /// 上一次被接受的读数与读取时刻。
    baseline: Option<(CpuTicks, Instant)>,
    /// 上一次按核读到的累计 tick，供下次同步计算各核忙闲。
    core_baseline: Option<Vec<CpuTicks>>,
}

impl CpuSampler {
    /// `window` 是期望的采样间隔（用于判断样本是否过期），最小 [`MIN_WINDOW`]。
    #[must_use]
    pub fn new(window: Duration) -> Self {
        Self {
            window: window.max(MIN_WINDOW),
            baseline: None,
            core_baseline: None,
        }
    }

    /// 读一次系统 tick 并与上一次求差。
    ///
    /// 返回 `None` 的三种情况都必须丢弃而不是硬算：首次采样；窗口太短（基准保留）；
    /// 间隔超过 3 倍窗口（睡眠/唤醒，基准重置）。
    pub fn sample(&mut self) -> Result<Option<CpuStat>, PlatformError> {
        let ticks = cpu_ticks()?;
        Ok(self.observe(ticks, Instant::now(), logical_cores()))
    }

    /// 同时返回总 CPU 百分比与各逻辑核实时占用率列表。
    pub fn sample_with_cores(&mut self) -> Result<(Option<CpuStat>, Vec<f64>), PlatformError> {
        let ticks = cpu_ticks()?;
        let cur_cores = read_processor_ticks().ok();
        let now = Instant::now();
        let prev_cores = self.core_baseline.take();
        let stat = self.observe(ticks, now, logical_cores());

        let core_usages = match (stat, prev_cores.as_ref(), cur_cores.as_ref()) {
            (Some(cpu), Some(prev), Some(cur)) if prev.len() == cur.len() => prev
                .iter()
                .zip(cur)
                .zip(0_u32..)
                .map(|((p, c), idx)| core_busy(idx, *p, *c, cpu.window_ms).busy_percent())
                .collect(),
            _ => Vec::new(),
        };

        // 仅当 baseline 已更新（首次或窗口达标 / 过期重置）时推进 core_baseline；
        // 若窗口太短被跳过，这里也保留旧基线以便下次求差。
        if let Some((_, base_at)) = self.baseline
            && base_at == now
        {
            self.core_baseline = cur_cores;
        } else {
            self.core_baseline = prev_cores;
        }
        Ok((stat, core_usages))
    }

    /// 用一份已经读到的 tick 推进状态机（纯逻辑，不读系统）。
    fn observe(&mut self, ticks: CpuTicks, now: Instant, cores: u32) -> Option<CpuStat> {
        let Some((prev, prev_at)) = self.baseline else {
            self.baseline = Some((ticks, now));
            return None;
        };
        let elapsed = now.saturating_duration_since(prev_at);
        if elapsed > self.window * STALE_FACTOR {
            // 睡眠/挂起：重置基准，下一次从头开始。
            self.baseline = Some((ticks, now));
            return None;
        }
        if elapsed < MIN_WINDOW {
            // 窗口太短：这次不报数，但**保留旧基准**，下一次窗口会更长。
            // 若在这里替换基准，连续点两下「重新读取」就会一直得到 100 ms 窗口的噪声值。
            return None;
        }
        self.baseline = Some((ticks, now));
        CpuStat::between(prev, ticks, millis(elapsed), cores)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const CORES: u32 = 10;

    /// 只有 user 与 idle 两态在走的累计 tick。
    fn ticks(user: u32, idle: u32) -> CpuTicks {
        CpuTicks {
            user,
            system: 0,
            idle,
            nice: 0,
        }
    }

    fn after(start: Instant, millis: u64) -> Instant {
        start + Duration::from_millis(millis)
    }

    #[test]
    fn first_observation_only_sets_the_baseline() {
        let mut sampler = CpuSampler::new(Duration::from_millis(1000));
        assert!(
            sampler
                .observe(ticks(100, 900), Instant::now(), CORES)
                .is_none(),
            "没有上一份 tick 时不能给出百分比"
        );
    }

    #[test]
    fn second_observation_after_a_full_window_reports_the_delta() {
        let mut sampler = CpuSampler::new(Duration::from_millis(1000));
        let start = Instant::now();
        sampler.observe(ticks(100, 900), start, CORES);

        // 窗口内 user +250 / idle +750 → 25% / 75%。
        let stat = sampler
            .observe(ticks(350, 1650), after(start, 1000), CORES)
            .expect("间隔足够且 tick 有增长时必须给出百分比");
        assert!((stat.user_percent - 25.0).abs() < 1e-9, "{stat:?}");
        assert!((stat.idle_percent - 75.0).abs() < 1e-9, "{stat:?}");
        assert_eq!(stat.window_ms, 1000);
        assert_eq!(stat.cores, CORES);
    }

    #[test]
    fn short_window_is_discarded_without_losing_the_baseline() {
        let mut sampler = CpuSampler::new(Duration::from_millis(1000));
        let start = Instant::now();
        sampler.observe(ticks(0, 0), start, CORES);

        assert!(
            sampler
                .observe(ticks(10, 90), after(start, 100), CORES)
                .is_none(),
            "100 ms 窗口必须被丢弃"
        );

        // 基准仍是 start：累计窗口 700 ms，差分也从 start 的 tick 算起。
        let stat = sampler
            .observe(ticks(70, 630), after(start, 700), CORES)
            .expect("累计窗口超过下限后必须出数");
        assert_eq!(stat.window_ms, 700, "短样本不能重置基准");
        assert!((stat.user_percent - 10.0).abs() < 1e-9, "{stat:?}");
    }

    #[test]
    fn stale_observation_is_dropped_and_becomes_the_new_baseline() {
        let mut sampler = CpuSampler::new(Duration::from_millis(500));
        let start = Instant::now();
        sampler.observe(ticks(0, 0), start, CORES);

        // 500 ms 窗口的过期阈值是 1500 ms。
        assert!(
            sampler
                .observe(ticks(900, 700), after(start, 1600), CORES)
                .is_none(),
            "超过 3 倍窗口的样本必须丢弃"
        );

        // 过期样本成了新基准：下一次只统计它之后的 600 ms。
        let stat = sampler
            .observe(ticks(930, 730), after(start, 2200), CORES)
            .expect("重置基准后的下一个完整窗口必须出数");
        assert_eq!(stat.window_ms, 600);
        assert!((stat.user_percent - 50.0).abs() < 1e-9, "{stat:?}");
    }

    #[test]
    fn stalled_ticks_report_nothing() {
        let mut sampler = CpuSampler::new(Duration::from_millis(1000));
        let start = Instant::now();
        sampler.observe(ticks(100, 900), start, CORES);
        assert!(
            sampler
                .observe(ticks(100, 900), after(start, 1000), CORES)
                .is_none(),
            "tick 没有增长时不能编造百分比"
        );
    }

    #[test]
    fn requested_window_is_raised_to_the_minimum() {
        // 请求 100 ms 也按 500 ms 算，过期阈值因此是 1500 ms 而不是 300 ms。
        let mut sampler = CpuSampler::new(Duration::from_millis(100));
        let start = Instant::now();
        sampler.observe(ticks(0, 0), start, CORES);
        assert!(
            sampler
                .observe(ticks(140, 1260), after(start, 1400), CORES)
                .is_some(),
            "1400 ms 没有超过 3 × 500 ms，不应被当成过期"
        );
    }
}
