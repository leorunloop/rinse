//! 面板裁定的规则层（“智能投放”）。
//!
//! 这一层只吃两个数字结构：[`DiskStat`] 与 [`MemoryStat`]，输出「面板 + 阈值 + 理由」。
//! 不接触路径、不读文件、不发网络请求、不执行任何动作，因此可以完全离线单测。
//!
//! 规则是确定性的：同样的输入永远得到同样的档位与同样的理由。
//! 选档结果由调用方写进 [`rinse_core::DispatchTrace`]（`chosen_by = "auto"`），
//! 人选的档位则记为 `"user"`——用户永远能看出这次是机器选的还是人选的。

#![forbid(unsafe_code)]

use rinse_core::{DiskStat, MIB, MemoryStat, Panel};

/// 所有决策共用的最小字节阈值：1 MiB，与 [`rinse_core::PlanConfig::for_panel`] 保持一致。
pub const MIN_BYTES: u64 = MIB;

/// 强力洗要求候选至少 30 天未变动，与 [`rinse_core::PlanConfig::for_panel`] 保持一致。
pub const HEAVY_MIN_AGE_DAYS: u64 = 30;

/// 磁盘空闲率**严格高于**此值走快洗。
pub const QUICK_FREE_PERCENT: f64 = 50.0;

/// 磁盘空闲率**严格低于**此值走强力洗。
pub const HEAVY_FREE_PERCENT: f64 = 15.0;

/// swap 使用率高于此值时追加排水建议。
pub const DRAIN_SWAP_PERCENT: f64 = 50.0;

/// 内存空闲率低于此值时追加排水建议。
pub const DRAIN_MEMORY_FREE_PERCENT: f64 = 15.0;

/// 一次选档的结果：面板、两个阈值、以及给人看的理由。
///
/// `reasons` 至少一条，说明本次为什么是这个档位（带实测百分比）；
/// 内存压力偏高时再追加一条「排水建议」。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DispatchDecision {
    pub panel: Panel,
    pub min_bytes: u64,
    pub min_age_days: u64,
    pub reasons: Vec<String>,
}

/// 选档策略：给定磁盘与内存状态，决定这一次用哪个面板。
pub trait DispatchPolicy {
    fn decide(&self, disk: &DiskStat, memory: &MemoryStat) -> DispatchDecision;
}

/// M1 的启发式规则：只看磁盘空闲率与内存压力，无模型、无网络、可复现。
///
/// 规则表（阈值见本模块常量）：
///
/// | 条件 | 面板 | `min_age_days` |
/// |---|---|---|
/// | 磁盘空闲率 > 50% | 快洗 `Quick` | 0 |
/// | 磁盘空闲率 < 15% | 强力洗 `Heavy` | 30 |
/// | 其余（15%–50%，含边界） | 标准洗 `Standard` | 0 |
///
/// 另：swap 使用率 > 50% 或内存空闲率 < 15% 时追加「排水建议：内存压力偏高」。
/// `min_bytes` 恒为 1 MiB。
#[derive(Debug, Default, Clone, Copy, PartialEq, Eq)]
pub struct HeuristicPolicy;

impl HeuristicPolicy {
    /// 与 `Default::default()` 等价的显式构造。
    #[must_use]
    pub const fn new() -> Self {
        Self
    }
}

impl DispatchPolicy for HeuristicPolicy {
    fn decide(&self, disk: &DiskStat, memory: &MemoryStat) -> DispatchDecision {
        let free_percent = disk.free_percent();
        let panel = if free_percent > QUICK_FREE_PERCENT {
            Panel::Quick
        } else if free_percent < HEAVY_FREE_PERCENT {
            Panel::Heavy
        } else {
            Panel::Standard
        };

        let mut reasons = Vec::with_capacity(2);
        reasons.push(panel_reason(disk, panel, free_percent));

        if let Some(hint) = drain_hint(memory) {
            reasons.push(hint);
        }

        DispatchDecision {
            panel,
            min_bytes: MIN_BYTES,
            min_age_days: if panel == Panel::Heavy {
                HEAVY_MIN_AGE_DAYS
            } else {
                0
            },
            reasons,
        }
    }
}

/// 选档依据，必须带上实测百分比（或明确说明取不到容量）。
fn panel_reason(disk: &DiskStat, panel: Panel, free_percent: f64) -> String {
    if disk.total_bytes == 0 {
        // `free_percent()` 在 total = 0 时返回 0.0，会落进强力洗分支；这里把话说清楚。
        return "磁盘容量未知（total_bytes = 0），无法计算空闲率，按最保守的强力洗处理。"
            .to_owned();
    }
    match panel {
        Panel::Quick => format!(
            "磁盘空闲率 {free_percent:.1}%（> {QUICK_FREE_PERCENT:.0}%），走快洗：空间充足，只清日常缓存即可。"
        ),
        Panel::Heavy => format!(
            "磁盘空闲率 {free_percent:.1}%（< {HEAVY_FREE_PERCENT:.0}%），走强力洗：空间紧张，需要深度清理。"
        ),
        Panel::Standard | Panel::Delicate => format!(
            "磁盘空闲率 {free_percent:.1}%（在 {HEAVY_FREE_PERCENT:.0}%–{QUICK_FREE_PERCENT:.0}% 之间），走标准洗：覆盖安全类型的日常垃圾，又不至于大动干戈。"
        ),
    }
}

/// 内存压力偏高时的排水建议；不满足阈值返回 `None`。
///
/// M1 的 `drain` 只报告、不释放，所以这里只给建议，不给“释放”承诺。
fn drain_hint(memory: &MemoryStat) -> Option<String> {
    let swap_percent = memory.swap_used_percent();
    let swap_high = swap_percent > DRAIN_SWAP_PERCENT;
    let memory_low = memory.free_percent < DRAIN_MEMORY_FREE_PERCENT;
    if !swap_high && !memory_low {
        return None;
    }

    let mut details = Vec::with_capacity(2);
    if swap_high {
        details.push(format!("swap 已用 {swap_percent:.1}%"));
    }
    if memory_low {
        details.push(format!("内存空闲 {:.1}%", memory.free_percent));
    }
    Some(format!(
        "排水建议：内存压力偏高（{}）。M1 的 drain 只报告不释放，建议先退出占用内存的应用或重启。",
        details.join("，")
    ))
}
