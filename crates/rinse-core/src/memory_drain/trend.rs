//! 内存足迹趋势的环形缓冲与泄漏嫌疑判定（只在内存里，不落盘）。

use super::model::{MemoryGrowthSignal, MemoryProcessGroup};

/// 趋势采样的步长（秒）。
pub const TREND_STEP_SECONDS: u64 = 10;
/// 趋势环形缓冲保留的帧数：180 帧 × 10 秒 = 30 分钟。
pub const TREND_CAPACITY: usize = 180;
/// 每帧只记录 Top N 分组，控制常驻内存（< 200 KB）。
pub const TREND_TOP_LIMIT: usize = 20;
/// 判定泄漏嫌疑所需的最小观测跨度（秒）：10 分钟。
const LEAK_MIN_SPAN_SECONDS: u64 = 600;
/// 判定泄漏嫌疑所需的最小净增长（300 MiB）。
const LEAK_MIN_DELTA_BYTES: i64 = 300 * 1024 * 1024;
/// 判定泄漏嫌疑所需的最小增长率（40%）。
const LEAK_MIN_RATIO: f64 = 0.40;
/// 「近 3 分钟未显著回落」的窗口（秒）。
const LEAK_RECENT_SECONDS: u64 = 180;
/// 近期最高点相对整段最高点的容许回落比例（低于它即视为已回落）。
const LEAK_RECENT_KEEP_RATIO: f64 = 0.85;

/// 一帧趋势：时间戳 + 该帧 Top N 分组的足迹。
#[derive(Debug, Clone)]
struct TrendFrame {
    at_unix: u64,
    entries: Vec<(String, u64)>,
}

/// 内存足迹趋势环形缓冲：只在内存里，10 秒一帧，最多 180 帧（30 分钟）。
///
/// 每帧只保留 Top [`TREND_TOP_LIMIT`] 个分组，常驻开销与进程总数无关。
/// 时间戳由调用方给出，测试可以完全离线构造时间轴。
#[derive(Debug, Default, Clone)]
pub struct MemoryTrendTracker {
    frames: Vec<TrendFrame>,
}

impl MemoryTrendTracker {
    /// 新建空缓冲。
    #[must_use]
    pub fn new() -> Self {
        Self {
            frames: Vec::with_capacity(TREND_CAPACITY),
        }
    }

    /// 当前是否到了记录下一帧的时间（依调用方给的 Unix 秒）。
    #[must_use]
    pub fn should_record(&self, now_unix: u64) -> bool {
        match self.frames.last() {
            None => true,
            Some(last) => now_unix >= last.at_unix && now_unix - last.at_unix >= TREND_STEP_SECONDS,
        }
    }

    /// 记录一帧；不足 10 秒、时间倒退或溢出容量时按规则忽略/淘汰。
    pub fn record(&mut self, now_unix: u64, groups: &[MemoryProcessGroup]) {
        if !self.should_record(now_unix) {
            return;
        }
        let mut entries: Vec<(String, u64)> = groups
            .iter()
            .map(|group| (group.id.clone(), group.footprint_bytes))
            .collect();
        entries.sort_by(|a, b| b.1.cmp(&a.1).then_with(|| a.0.cmp(&b.0)));
        entries.truncate(TREND_TOP_LIMIT);
        if self.frames.len() == TREND_CAPACITY {
            self.frames.remove(0);
        }
        self.frames.push(TrendFrame {
            at_unix: now_unix,
            entries,
        });
    }

    /// 已记录的帧数。
    #[must_use]
    pub fn frame_count(&self) -> usize {
        self.frames.len()
    }

    /// 某个分组的增长信号；数据不足（少于 2 帧或跨度不足 1 分钟）时为 `None`。
    #[must_use]
    pub fn growth_for(&self, group_id: &str) -> Option<MemoryGrowthSignal> {
        let points: Vec<(u64, u64)> = self
            .frames
            .iter()
            .filter_map(|frame| {
                frame
                    .entries
                    .iter()
                    .find(|(id, _)| id == group_id)
                    .map(|(_, bytes)| (frame.at_unix, *bytes))
            })
            .collect();
        let (first, last) = (points.first()?, points.last()?);
        let span_seconds = last.0.saturating_sub(first.0);
        if points.len() < 2 || span_seconds < 60 {
            return None;
        }
        let delta_bytes = i64::try_from(last.1).ok()? - i64::try_from(first.1).ok()?;
        let window_minutes = u32::try_from(span_seconds / 60).unwrap_or(u32::MAX).max(1);
        let is_leaking_suspected = span_seconds >= LEAK_MIN_SPAN_SECONDS
            && delta_bytes >= LEAK_MIN_DELTA_BYTES
            && first.1 > 0
            && (delta_bytes as f64) >= LEAK_MIN_RATIO * (first.1 as f64)
            && rises_steadily(&points);
        Some(MemoryGrowthSignal {
            window_minutes,
            delta_bytes,
            is_leaking_suspected,
        })
    }
}

/// 后半段均值高于前半段，且近 3 分钟没有显著回落。
fn rises_steadily(points: &[(u64, u64)]) -> bool {
    let mid = points.len() / 2;
    let mean = |slice: &[(u64, u64)]| -> f64 {
        if slice.is_empty() {
            return 0.0;
        }
        let sum: u128 = slice.iter().map(|(_, bytes)| u128::from(*bytes)).sum();
        sum as f64 / slice.len() as f64
    };
    if mean(&points[mid..]) <= mean(&points[..mid]) {
        return false;
    }
    let last_at = points.last().map_or(0, |(at, _)| *at);
    let overall_max = points.iter().map(|(_, bytes)| *bytes).max().unwrap_or(0);
    let recent_max = points
        .iter()
        .filter(|(at, _)| last_at.saturating_sub(*at) <= LEAK_RECENT_SECONDS)
        .map(|(_, bytes)| *bytes)
        .max()
        .unwrap_or(0);
    overall_max > 0 && (recent_max as f64) >= LEAK_RECENT_KEEP_RATIO * (overall_max as f64)
}

/// 给分组填上来自趋势缓冲的增长信号。
pub fn attach_growth(groups: &mut [MemoryProcessGroup], tracker: Option<&MemoryTrendTracker>) {
    let Some(tracker) = tracker else {
        return;
    };
    for group in groups.iter_mut() {
        group.growth = tracker.growth_for(&group.id);
    }
}
