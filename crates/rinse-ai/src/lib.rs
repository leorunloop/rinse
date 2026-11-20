//! 面板裁定的规则层（“智能投放”）。
//!
//! 这一层只吃两个数字结构：[`DiskStat`] 与 [`MemoryStat`]，输出「面板 + 阈值 + 理由」。
//! 不接触路径、不读文件、不发网络请求、不执行任何动作，因此可以完全离线单测。
//!
//! 规则是确定性的：同样的输入永远得到同样的档位与同样的理由。
//! 选档结果由调用方写进 [`rinse_core::DispatchTrace`]（`chosen_by = "auto"`），
//! 人选的档位则记为 `"user"`——用户永远能看出这次是机器选的还是人选的。

#![forbid(unsafe_code)]

use rinse_core::{DiskStat, MIB, MemoryStat, Panel, PressureLevel};

/// 所有决策共用的最小字节阈值：1 MiB，与 [`rinse_core::PlanConfig::for_panel`] 保持一致。
pub const MIN_BYTES: u64 = MIB;

/// 强力洗要求候选至少 30 天未变动，与 [`rinse_core::PlanConfig::for_panel`] 保持一致。
pub const HEAVY_MIN_AGE_DAYS: u64 = 30;

/// 磁盘**可用率**严格高于此值走快洗。
///
/// 口径是 important-usage：`(总量 − 已用) / 总量`，把可清除空间也算作可用，
/// 与 Finder 显示的数字一致（分析稿 §D3）。**不是** `f_bavail` 的真实可写比例——
/// 后者会把「系统随时能腾出来」的空间当成已用，导致档位比用户预期更激进。
pub const QUICK_AVAILABLE_PERCENT: f64 = 50.0;

/// 磁盘**可用率**（口径同 [`QUICK_AVAILABLE_PERCENT`]）严格低于此值走强力洗。
pub const HEAVY_AVAILABLE_PERCENT: f64 = 15.0;

/// 一次选档的结果：面板、两个阈值、以及给人看的理由。
///
/// `reasons` 至少一条，说明本次为什么是这个档位（带实测百分比）；
/// 内核报告内存压力偏高时再追加一条「排水建议」。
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

/// M1 的启发式规则：只看磁盘可用率与内核内存压力，无模型、无网络、可复现。
///
/// 规则表（阈值见本模块常量）：
///
/// | 条件 | 面板 | `min_age_days` |
/// |---|---|---|
/// | 磁盘可用率（含可清除空间）> 50% | 快洗 `Quick` | 0 |
/// | 磁盘可用率（含可清除空间）< 15% | 强力洗 `Heavy` | 30 |
/// | 其余（15%–50%，含边界） | 标准洗 `Standard` | 0 |
///
/// 另：内核压力等级为 `warning` / `critical` 时追加「排水建议」。
/// 压力只看内核等级，不再用内存空闲率或 swap 占比推导（分析稿 §D2）。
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
        let available_percent = disk.available_percent();
        let panel = if available_percent > QUICK_AVAILABLE_PERCENT {
            Panel::Quick
        } else if available_percent < HEAVY_AVAILABLE_PERCENT {
            Panel::Heavy
        } else {
            Panel::Standard
        };

        let mut reasons = Vec::with_capacity(2);
        reasons.push(panel_reason(disk, panel, available_percent));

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
/// 触发条件只有 [`PressureLevel::is_pressured`]：macOS 的 swap 总量是动态增长的，
/// 拿它当分母算百分比没有可比性，而且「swap 用得多」并不等于「此刻内存吃紧」
/// （分析稿 §D2）。swap 字节数只作为理由里的现场数据，不参与判定。
///
/// M1 的 `drain` 只报告、不释放，所以这里只给建议，不给“释放”承诺。
fn drain_hint(memory: &MemoryStat) -> Option<String> {
    if !memory.pressure.is_pressured() {
        return None;
    }
    Some(format!(
        "排水建议：内存压力{}（内核压力等级，swap 已用 {} / 已分配 {}）。M1 的 drain 只报告不释放，建议先退出占用内存的应用或重启。",
        pressure_zh(memory.pressure),
        bytes_human(memory.swap_used_bytes),
        bytes_human(memory.swap_total_bytes),
    ))
}

/// 压力等级的中文标签，与 `rinse-cli` 的 `human::pressure_zh` 保持同一套说法。
///
/// 理由文案要能脱离 CLI 单独阅读（FFI 也会把它发给 SwiftUI），所以这里保留一份；
/// 但它只影响措辞，不参与任何判断。
const fn pressure_zh(pressure: PressureLevel) -> &'static str {
    match pressure {
        PressureLevel::Normal => "正常",
        PressureLevel::Warning => "偏高",
        PressureLevel::Critical => "危急",
        PressureLevel::Unknown => "未知",
    }
}

/// 把字节数写成人类可读的 GB/MB（**十进制**，与 CLI、Finder、活动监视器一致）。
///
/// 理由文案里要出现 swap 的「已用 / 已分配」，直接写原始字节数没人读得懂；
/// 而 `rinse-ai` 不能反向依赖 `rinse-cli` 的格式化模块，所以保留这份最小的换算。
/// 用 10^9 而不是 GiB：展示层统一十进制，否则同一份理由里会出现两种量纲。
fn bytes_human(bytes: u64) -> String {
    const GB: f64 = 1_000_000_000.0;
    const MB: f64 = 1_000_000.0;
    let value = bytes as f64;
    if value >= GB {
        format!("{:.1} GB", value / GB)
    } else if value >= MB {
        format!("{:.1} MB", value / MB)
    } else {
        format!("{bytes} B")
    }
}
