//! 内存释放的领域数据结构（纯数据，无逻辑）。

use serde::{Deserialize, Serialize};

use crate::report::MemoryStat;
use crate::{SCHEMA_VERSION, unix_now};

/// 一个分组的来源形态。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ProcessGroupKind {
    /// 来自一个 `.app` 包：主进程与它的 Helper / Renderer / XPC 合并。
    AppBundle,
    /// 不在 `.app` 内的用户进程（`gopls`、`node`、`python` 等）。
    StandaloneProcess,
    /// 系统关键进程：只读展示，不可勾选。
    SystemProtected,
}

/// 建议的安全分层；本阶段只用于描述，执行由后续阶段负责。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum DrainSafetyTier {
    /// 无窗口后台应用：推荐释放。
    Recommended,
    /// 使用中或活跃的应用：手动可选。
    UserOptional,
    /// 无独立 UI 的大户子进程：可单独重置。
    SubprocessReset,
    /// 系统关键进程：禁止勾选。
    SystemProtected,
}

/// 某分组在观测窗口内的增长信号。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct MemoryGrowthSignal {
    /// 观测跨度（分钟）；至少为 1。
    pub window_minutes: u32,
    /// 窗口内的净增长字节（可负）。
    pub delta_bytes: i64,
    /// 是否达到「疑似泄漏」的判定阈值。
    pub is_leaking_suspected: bool,
}

/// 分组内的一个子进程明细。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ProcessChildEntry {
    /// 进程号。
    pub pid: i32,
    /// 进程名（可执行文件名）。
    pub name: String,
    /// 物理内存足迹（字节）。
    pub footprint_bytes: u64,
    /// 是否属于「可重置的大户子进程」（Helper / Renderer / Plugin / LSP 且 ≥ 256 MB）。
    pub resettable_subprocess: bool,
}

/// 按 `.app` 或进程树聚合后的一个内存分组。
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct MemoryProcessGroup {
    /// 稳定 ID：`app:<bundle_id|path>`、`proc:<name>`、`sys:<name>`。
    pub id: String,
    /// 来源形态。
    pub kind: ProcessGroupKind,
    /// 展示名。
    pub name: String,
    /// Bundle ID（仅 `.app` 分组可能有）。
    pub bundle_id: Option<String>,
    /// `.app` 路径（仅 `.app` 分组可能有）。
    pub bundle_path: Option<String>,
    /// 主进程 PID（组内足迹最大的那个）。
    pub primary_pid: i32,
    /// 组内全部 PID，按升序。
    pub pids: Vec<i32>,
    /// 组内进程数。
    pub process_count: u32,
    /// 组内足迹合计（字节）。
    pub footprint_bytes: u64,
    /// 是否全部来自 `ri_phys_footprint`；有任一进程降级为 RSS 时为 `false`。
    pub footprint_exact: bool,
    /// 组内 CPU 占比合计（0–100）；本次没有差值窗口时为 0。
    pub cpu_percent: f64,
    /// 组内是否有进程处于高磁盘 I/O 活跃（应避免误选）。
    pub disk_io_active: bool,
    /// 是否受保护（系统关键进程或 Rinse 自身）。
    pub protected: bool,
    /// 受保护的原因（给人看的中文）。
    pub protected_reason: Option<String>,
    /// 增长信号；趋势数据不足时为 `None`。
    pub growth: Option<MemoryGrowthSignal>,
    /// 子进程明细（不含主进程），按足迹降序。
    pub children: Vec<ProcessChildEntry>,
}

/// 一次内存诊断快照：系统读数 + 分组。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct MemoryDiagnosisSnapshot {
    /// 内存与 swap 读数。
    pub memory: MemoryStat,
    /// 全部分组，按足迹降序。
    pub groups: Vec<MemoryProcessGroup>,
}

/// 用户的释放意图；为未来 AI 场景化释放预留。
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct DrainUserIntent {
    /// 希望腾出的字节数。
    pub target_free_bytes: Option<u64>,
    /// 必须保留的 Bundle ID。
    pub keep_bundle_ids: Vec<String>,
    /// 用户自己写的一句话（例如「准备剪 4K 视频」）。
    pub note: Option<String>,
}

/// 规则层给出的释放建议。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct MemoryDrainAdvice {
    /// 策略名：当前恒为 `heuristic`。
    pub policy: String,
    /// 一句话诊断摘要。
    pub headline: String,
    /// 建议释放的分组 ID（已过 [`filter_drain_targets`] 兜底）。
    pub recommended_group_ids: Vec<String>,
    /// 诚实边界说明。
    pub notes: Vec<String>,
}

/// `rinse_memory_drain_snapshot_json` 的响应载荷。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct MemoryDrainSnapshotReport {
    /// 恒为 [`SCHEMA_VERSION`]。
    pub schema_version: u32,
    /// 生成时间（Unix 秒）。
    pub generated_at_unix: u64,
    /// 内存与 swap 读数。
    pub memory: MemoryStat,
    /// 全部分组。
    pub groups: Vec<MemoryProcessGroup>,
    /// 规则层建议。
    pub advice: MemoryDrainAdvice,
}

impl MemoryDrainSnapshotReport {
    /// 填上格式版本与生成时间。
    #[must_use]
    pub fn new(
        memory: MemoryStat,
        groups: Vec<MemoryProcessGroup>,
        advice: MemoryDrainAdvice,
    ) -> Self {
        Self {
            schema_version: SCHEMA_VERSION,
            generated_at_unix: unix_now(),
            memory,
            groups,
            advice,
        }
    }
}

/// 平台层采集到一个进程的原始读数（尚未归组）。
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct RawProcessSample {
    /// 进程号。
    pub pid: i32,
    /// 父进程号。
    pub ppid: i32,
    /// 属主 UID。
    pub uid: u32,
    /// 进程名（可执行文件名优先）。
    pub name: String,
    /// 可执行文件路径（读不到时为 `None`）。
    pub executable_path: Option<String>,
    /// 所属 `.app` 的 Bundle ID。
    pub bundle_id: Option<String>,
    /// 所属 `.app` 的绝对路径。
    pub bundle_path: Option<String>,
    /// 所属 `.app` 的展示名。
    pub bundle_name: Option<String>,
    /// 物理内存足迹（字节）。
    pub footprint_bytes: u64,
    /// 足迹是否来自 `ri_phys_footprint`；降级为 RSS 时为 `false`。
    pub footprint_exact: bool,
    /// CPU 占比（0–100）；没有差值窗口时为 `None`。
    pub cpu_percent: Option<f64>,
    /// 本采样窗口内是否处于高磁盘 I/O 活跃。
    pub disk_io_active: bool,
}

/// 安全硬护栏：剔除不存在或受保护的分组 ID，保持输入顺序并去重。
///
/// 规则层与未来的 AI 层都必须经过这里，才能把 ID 交回界面渲染勾选框。
#[must_use]
pub fn filter_drain_targets(
    groups: &[MemoryProcessGroup],
    candidate_ids: &[String],
) -> Vec<String> {
    let mut kept: Vec<String> = Vec::with_capacity(candidate_ids.len());
    for id in candidate_ids {
        let Some(group) = groups.iter().find(|group| &group.id == id) else {
            continue;
        };
        if group.protected || kept.iter().any(|existing| existing == id) {
            continue;
        }
        kept.push(id.clone());
    }
    kept
}
