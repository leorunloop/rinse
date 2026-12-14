//! 面板裁定的规则层（“智能投放”）。
//!
//! 这一层只吃两个数字结构：[`DiskStat`] 与 [`MemoryStat`]，输出「面板 + 理由」。
//! 不接触路径、不读文件、不发网络请求、不执行任何动作，因此可以完全离线单测。
//!
//! 规则是确定性的：同样的输入永远得到同样的档位与同样的理由。
//! 选档结果由调用方写进 [`rinse_core::DispatchTrace`] 并标明是策略选的，
//! 用户永远能看出这次是机器选的还是人选的。

#![forbid(unsafe_code)]

pub mod drain;
pub mod review;
pub mod space_policy;

pub use drain::{HeuristicDrainPolicy, MemoryDrainPolicy, POLICY_NAME};
pub use review::{ApplyReviewAdvice, ApplyReviewInput, HeuristicReviewPolicy, ReviewPolicy};
pub use space_policy::{
    HeuristicSpacePolicy, SpaceCategoryStats, SpaceDiagnosisDirectory, SpaceDiagnosisSummary,
    SpaceInsightAdvice, SpaceInsightPolicy,
};

use rinse_core::text::{format_bytes, pressure_label};
use rinse_core::{DiskStat, MemoryStat, Panel};

/// 磁盘**可用率**严格高于此值走快洗。
///
/// 口径是 important-usage：`(总量 − 已用) / 总量`，把可清除空间也算作可用，
/// 与 Finder 显示的数字一致。**不是** `f_bavail` 的真实可写比例——
/// 后者会把「系统随时能腾出来」的空间当成已用，导致档位比用户预期更激进。
pub const QUICK_AVAILABLE_PERCENT: f64 = 50.0;

/// 磁盘**可用率**（口径同 [`QUICK_AVAILABLE_PERCENT`]）严格低于此值走强力洗。
pub const HEAVY_AVAILABLE_PERCENT: f64 = 15.0;

/// 一次选档的结果：面板，以及给人看的理由。
///
/// 这里不带阈值：阈值只有一个来源，就是规划器对该面板实际使用的
/// [`rinse_core::PlanConfig`]，由调用方在留痕时读取。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DispatchDecision {
    /// 选中的面板。
    pub panel: Panel,
    /// 至少一条：第一条说明为什么是这个档位（带实测百分比）；
    /// 内核报告内存压力偏高时再追加一条「排水建议」。
    pub reasons: Vec<String>,
}

/// 选档策略：给定磁盘与内存状态，决定这一次用哪个面板。
pub trait DispatchPolicy {
    /// 按当前磁盘与内存状态选一个面板，并说明理由。
    fn decide(&self, disk: &DiskStat, memory: &MemoryStat) -> DispatchDecision;
}

/// M1 的启发式规则：只看磁盘可用率与内核内存压力，无模型、无网络、可复现。
///
/// | 条件 | 面板 |
/// |---|---|
/// | 磁盘可用率（含可清除空间）> 50% | 快洗 `Quick` |
/// | 磁盘可用率（含可清除空间）< 15% | 强力洗 `Heavy` |
/// | 其余（15%–50%，含边界） | 标准洗 `Standard` |
///
/// 另：内核压力等级为 `warning` / `critical` 时追加「排水建议」。
/// 压力只看内核等级，不用内存空闲率或 swap 占比推导——内核已经给出判断，
/// 自算的百分比与它对不上，而 swap 总量是动态增长的，做分母没有可比性。
#[derive(Debug, Default, Clone, Copy, PartialEq, Eq)]
pub struct HeuristicPolicy;

impl DispatchPolicy for HeuristicPolicy {
    fn decide(&self, disk: &DiskStat, memory: &MemoryStat) -> DispatchDecision {
        let available_percent = disk.available_percent();
        let panel = if available_percent > QUICK_AVAILABLE_PERCENT {
            Panel::Quick
        } else if available_percent < HEAVY_AVAILABLE_PERCENT {
            Panel::Heavy
        } else {
            Panel::Standard
        };

        let mut reasons = vec![panel_reason(disk, panel, available_percent)];
        reasons.extend(drain_hint(memory));

        DispatchDecision { panel, reasons }
    }
}

/// 选档依据，必须带上实测百分比（或明确说明取不到容量）。
fn panel_reason(disk: &DiskStat, panel: Panel, available_percent: f64) -> String {
    if disk.total_bytes == 0 {
        // `available_percent()` 在 total = 0 时返回 0.0，会落进强力洗分支；这里把话说清楚。
        return "磁盘容量未知（total_bytes = 0），无法计算可用率，按最保守的强力洗处理。"
            .to_owned();
    }
    match panel {
        Panel::Quick => format!(
            "磁盘可用率 {available_percent:.1}%（important-usage 口径，含可清除空间；> {QUICK_AVAILABLE_PERCENT:.0}%），走快洗：空间充足，只清日常缓存即可。"
        ),
        Panel::Heavy => format!(
            "磁盘可用率 {available_percent:.1}%（important-usage 口径，含可清除空间；< {HEAVY_AVAILABLE_PERCENT:.0}%），走强力洗：空间紧张，需要深度清理。"
        ),
        Panel::Standard | Panel::Delicate => format!(
            "磁盘可用率 {available_percent:.1}%（important-usage 口径，含可清除空间；在 {HEAVY_AVAILABLE_PERCENT:.0}%–{QUICK_AVAILABLE_PERCENT:.0}% 之间），走标准洗：覆盖安全类型的日常垃圾，又不至于大动干戈。"
        ),
    }
}

/// 内核报告内存压力偏高时的排水建议；压力正常或未知返回 `None`。
///
/// 触发条件只有 [`rinse_core::PressureLevel::is_pressured`]：macOS 的 swap 总量是动态增长的，
/// 拿它当分母算百分比没有可比性，而且「swap 用得多」并不等于「此刻内存吃紧」。
/// swap 字节数只作为理由里的现场数据，不参与判定。
///
/// M1 的 `drain` 只报告、不释放，所以这里只给建议，不给“释放”承诺。
fn drain_hint(memory: &MemoryStat) -> Option<String> {
    if !memory.pressure.is_pressured() {
        return None;
    }
    Some(format!(
        "排水建议：内存压力{}（内核压力等级，swap 已用 {} / 已分配 {}）。M1 的 drain 只报告不释放，建议先退出占用内存的应用或重启。",
        pressure_label(memory.pressure),
        format_bytes(memory.swap_used_bytes),
        format_bytes(memory.swap_total_bytes),
    ))
}
