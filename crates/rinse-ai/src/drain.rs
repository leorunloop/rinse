//! 内存释放的规则层：把诊断快照翻译成一句人话与一份可勾选的目标。
//!
//! 与选档规则同源的约束：不读文件、不联网、不看时间，同样输入永远同样输出，
//! 因此可以完全离线单测。这一层**只给建议**，动作永远由用户在面板上确认后执行；
//! 所有建议在返回前都过一遍 [`filter_drain_targets`]，受保护组无处逃逸。

#![forbid(unsafe_code)]

use rinse_core::memory_drain::{
    DrainUserIntent, MemoryDiagnosisSnapshot, MemoryDrainAdvice, MemoryProcessGroup,
    ProcessGroupKind, filter_drain_targets,
};
use rinse_core::text::{format_bytes, pressure_label};

/// 策略名：写进 JSON 的 `advice.policy`。
pub const POLICY_NAME: &str = "heuristic";
/// 值得推荐的最小足迹：低于它的组点多于收益，纳入只会让清单变噪音。
const MIN_RECOMMEND_BYTES: u64 = 200 * 1024 * 1024;
/// 一次最多推荐多少个组：再多用户也不会逐条读完。
const MAX_RECOMMENDED: usize = 6;
/// 高 CPU 活跃阈值：正在编译 / 导出 / 跑模型的应用不该被推荐退出。
pub const HIGH_CPU_ACTIVE_PERCENT: f64 = 5.0;

/// 释放策略：给定诊断快照（与可选意图）给出建议。
pub trait MemoryDrainPolicy {
    /// 产出建议；实现必须确定性、离线、且只包含非受保护分组。
    fn advise(
        &self,
        snapshot: &MemoryDiagnosisSnapshot,
        intent: Option<&DrainUserIntent>,
    ) -> MemoryDrainAdvice;
}

/// 确定性规则：按足迹挑出「可以安全关掉」的后台应用，附一句诚实的诊断。
#[derive(Debug, Default, Clone, Copy, PartialEq, Eq)]
pub struct HeuristicDrainPolicy;

impl MemoryDrainPolicy for HeuristicDrainPolicy {
    fn advise(
        &self,
        snapshot: &MemoryDiagnosisSnapshot,
        intent: Option<&DrainUserIntent>,
    ) -> MemoryDrainAdvice {
        let candidates = recommendable(snapshot, intent);
        // 二次兜底：受保护 / 不存在 / 重复的 ID 在这里被剔除。
        let recommended_group_ids = filter_drain_targets(&snapshot.groups, &candidates);
        let headline = headline(snapshot, &recommended_group_ids);
        MemoryDrainAdvice {
            policy: POLICY_NAME.to_owned(),
            headline,
            recommended_group_ids,
            notes: notes(snapshot),
        }
    }
}

/// 可推荐的组：非受保护、非高磁盘 I/O、非系统进程、足迹够大，按足迹降序取前几个。
fn recommendable(
    snapshot: &MemoryDiagnosisSnapshot,
    intent: Option<&DrainUserIntent>,
) -> Vec<String> {
    let keep = intent
        .map(|intent| intent.keep_bundle_ids.as_slice())
        .unwrap_or(&[]);
    let mut groups: Vec<&MemoryProcessGroup> = snapshot
        .groups
        .iter()
        .filter(|group| {
            !group.protected
                && !group.disk_io_active
                && group.kind == ProcessGroupKind::AppBundle
                && group.cpu_percent < HIGH_CPU_ACTIVE_PERCENT
                && group.footprint_bytes >= MIN_RECOMMEND_BYTES
        })
        .filter(|group| {
            group
                .bundle_id
                .as_deref()
                .is_none_or(|id| !keep.iter().any(|kept| kept == id))
        })
        .collect();
    groups.sort_by(|a, b| {
        b.footprint_bytes
            .cmp(&a.footprint_bytes)
            .then_with(|| a.name.cmp(&b.name))
    });
    groups
        .into_iter()
        .take(MAX_RECOMMENDED)
        .map(|group| group.id.clone())
        .collect()
}

/// 一句诊断：先说压力与占比，再说这批目标能腾出多少。
fn headline(snapshot: &MemoryDiagnosisSnapshot, recommended: &[String]) -> String {
    let memory = &snapshot.memory;
    let used_percent = memory.used_percent();
    let pressure = pressure_label(memory.pressure);
    let total_bytes = recommended
        .iter()
        .filter_map(|id| snapshot.groups.iter().find(|group| &group.id == id))
        .fold(0_u64, |sum, group| {
            sum.saturating_add(group.footprint_bytes)
        });
    let total = format_bytes(total_bytes);

    if recommended.is_empty() {
        return format!(
            "当前已用 {used_percent:.1}%（内存压力{pressure}），没有可安全释放的后台应用；压缩内存 {compressed} 由系统管理。",
            compressed = format_bytes(memory.compressed_bytes)
        );
    }
    match memory.pressure {
        rinse_core::PressureLevel::Critical => format!(
            "内存压力{pressure}：已用 {used_percent:.1}%，{count} 个后台应用合计 {total}。建议先退出它们，再用「活动监视器」排查异常占用。",
            count = recommended.len()
        ),
        rinse_core::PressureLevel::Warning => format!(
            "内存压力{pressure}：已用 {used_percent:.1}%，{count} 个后台应用合计 {total}，温和退出即可回收大部分。",
            count = recommended.len()
        ),
        rinse_core::PressureLevel::Normal => format!(
            "当前已用 {used_percent:.1}%（内存压力正常），{count} 个后台应用合计 {total}；现在释放只是腾出余量，并非必须。",
            count = recommended.len()
        ),
        rinse_core::PressureLevel::Unknown => format!(
            "未读到内核内存压力等级（已用 {used_percent:.1}%）。{count} 个后台应用合计 {total}，可作为保守的释放参考。",
            count = recommended.len()
        ),
    }
}

/// 诚实边界：三条固定说明，与数字无关的部分不随场景变化。
fn notes(snapshot: &MemoryDiagnosisSnapshot) -> Vec<String> {
    let memory = &snapshot.memory;
    vec![
        format!(
            "文件缓存（{cache}）不计入已用内存，系统需要时会自动回收。",
            cache = format_bytes(memory.file_cache_bytes)
        ),
        format!(
            "压缩内存（{compressed}）由内核压缩器持有，应用退出后系统会逐步回收，不能直接清空。",
            compressed = format_bytes(memory.compressed_bytes)
        ),
        "Swap 是动态增长的备用内存，温和退出应用不会清空 swap；Rinse 不做内存施压，也不强杀进程。"
            .to_owned(),
    ]
}
