//! 一键清理的数据契约（ABI 3）。
//!
//! 与 `Plan` 一样，JSON 键一律英文 + `snake_case`，加字段不升 `SCHEMA_VERSION`，
//! 改名、删除、改类型或改字段语义必须升。
//!
//! 这一层只描述「请求长什么样、结果怎么记账」，**不做任何判断**：
//! 安全校验与执行状态机在 [`crate::executor`]，落盘与废纸篓在 `rinse-macos`。

use std::path::PathBuf;

use serde::{Deserialize, Serialize};

use crate::model::Risk;
use crate::uninstall_model::UninstallCategory;

/// 一条待执行的清理项。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ApplyItem {
    /// 稳定 id，来自扫描结果的 `Finding::id`；用于把结果对回到列表行。
    pub finding_id: String,
    /// 绝对路径。执行前会再次校验它仍在 `$HOME` 内。
    pub path: PathBuf,
    /// 计划里的字节数。实际大小与它不一致时跳过并记原因。
    pub bytes: u64,
    /// 客户端认定的风险等级。执行器**不完全相信它**：`High` 无条件拒绝。
    pub risk: Risk,
    /// 采取的动作。当前只支持 `move_to_trash`。
    pub action: CleanAction,
}

/// 清理动作。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum CleanAction {
    /// 移入系统废纸篓（可恢复）。这是唯一被实现的动作。
    MoveToTrash,
}

/// `apply` 的请求体。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ApplyRequest {
    /// 允许域根：所有路径都必须严格位于它之内。
    pub home: PathBuf,
    /// 给人看的范围名（如「全部」「包管理器缓存」），只用于生成 journal 与结果文案。
    pub scope_label: String,
    /// 是否允许执行 `Caution` 项。`false` 时 `Caution` 一律跳过。
    pub allow_caution: bool,
    /// 待执行项，按用户勾选顺序。
    pub items: Vec<ApplyItem>,
}

/// 单条清理结果的状态。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ApplyStatus {
    /// 已移入废纸篓。
    Trashed,
    /// 因安全校验未通过或已被移出而跳过。
    Skipped,
    /// 系统调用失败（权限、占用、IO）。
    Failed,
}

/// 跳过原因的结构化分类。
///
/// 界面按它聚合「为什么没清掉」，不再从 [`ApplyOutcome::reason`] 的文案里猜。
/// `reason` 仍然保留：它是给人看的逐条说明，措辞可以随时改，分类不受影响。
///
/// 取值集合对旧客户端是开放的：未知值在 Swift 侧安全落回 `unknown`，
/// 因此**增加取值不升 `SCHEMA_VERSION`**；删改取值或改变含义必须升。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ApplySkipCode {
    /// 目标正被进程打开或写入。
    InUse,
    /// 目标在扫描后已经不存在。
    Missing,
    /// 目标已变成符号链接；执行器拒绝跟随。
    Symlink,
    /// 目标位于其他卷（可能是外接盘）。
    CrossDevice,
    /// 目标越出允许域。
    OutOfScope,
    /// 风险等级不允许清理（`High`，或未授权的 `Caution`）。
    RiskDenied,
    /// 与批次内已有条目重复，或位于已移出的父目录之下。
    DuplicateOrNested,
    /// 占用探测失败；查不清就不动。
    ProbeFailed,
}

/// 单条清理结果。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ApplyOutcome {
    /// 对应请求里的 `finding_id`。
    pub finding_id: String,
    /// 原路径。
    pub path: PathBuf,
    /// 本条结果。
    pub status: ApplyStatus,
    /// 计划字节数。
    pub bytes: u64,
    /// 实际落点（仅 `Trashed` 时有值）。回滚要靠它找回文件。
    pub trashed_path: Option<PathBuf>,
    /// 跳过或失败的原因（`Trashed` 时为 `None`）。
    pub reason: Option<String>,
    /// 跳过原因的结构化分类；成功、系统失败或旧版内核未提供时为 `None`。
    ///
    /// 可选追加字段：旧内核的 JSON 没有它也能正常解码。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub skip_code: Option<ApplySkipCode>,
    /// 占用目标、导致跳过的进程名（已排序去重；仅 [`ApplySkipCode::InUse`] 时可能非空）。
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub blocking_processes: Vec<String>,
}

/// `apply` 的结果。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ApplyReport {
    /// 恒为 [`crate::SCHEMA_VERSION`]。
    pub schema_version: u32,
    /// 本次批次 id。回滚时要用它。
    pub batch_id: String,
    /// journal 文件路径。
    pub journal_path: PathBuf,
    /// 完成时间（Unix 秒）。
    pub completed_at_unix: u64,
    /// 成功移出的条数。
    pub trashed_count: u64,
    /// 成功移出的字节合计（按计划值累加，不是重新 stat 的结果）。
    pub trashed_bytes: u64,
    /// 跳过条数。
    pub skipped_count: u64,
    /// 失败条数。
    pub failed_count: u64,
    /// 逐条结果，顺序与请求一致。
    pub outcomes: Vec<ApplyOutcome>,
}

/// `rollback` 的请求体。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct RollbackRequest {
    /// 允许域根。
    pub home: PathBuf,
    /// 要撤销的批次 id。
    pub batch_id: String,
}

/// 单条回滚结果的状态。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum RollbackStatus {
    /// 已放回原路径。
    Restored,
    /// 安全跳过（原路径已被重建、废纸篓里已不存在等）。
    Skipped,
    /// 系统调用失败。
    Failed,
}

/// 单条回滚结果。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct RollbackOutcome {
    /// 对应批次的 `finding_id`。
    pub finding_id: String,
    /// 原路径。
    pub path: PathBuf,
    /// 从哪个废纸篓路径放回。
    pub trashed_path: PathBuf,
    /// 本条结果。
    pub status: RollbackStatus,
    /// 跳过或失败的原因（`Restored` 时为 `None`）。
    pub reason: Option<String>,
}

/// `rollback` 的结果。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct RollbackReport {
    /// 恒为 [`crate::SCHEMA_VERSION`]。
    pub schema_version: u32,
    /// 被撤销的批次 id。
    pub batch_id: String,
    /// 完成时间（Unix 秒）。
    pub completed_at_unix: u64,
    /// 成功放回的条数。
    pub restored_count: u64,
    /// 跳过条数。
    pub skipped_count: u64,
    /// 失败条数。
    pub failed_count: u64,
    /// 逐条结果，顺序为**逆序**（与执行顺序相反）。
    pub outcomes: Vec<RollbackOutcome>,
}

/// 一个批次的持久化记录：从头到尾完整可重放。
///
/// 写盘顺序决定了崩溃安全：批次头与计划项先落盘并 `fsync`，之后每执行一条更新一次。
/// 因此任何时刻崩溃，journal 里都至少能说明「本来打算做什么」。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct JournalRecord {
    /// 恒为 [`crate::SCHEMA_VERSION`]。
    pub schema_version: u32,
    /// 批次 id，与文件名一致。
    pub batch_id: String,
    /// 范围名（来自请求的 `scope_label`）。
    pub scope_label: String,
    /// 是否允许了 `Caution` 项。
    pub allow_caution: bool,
    /// 批次开始时间（Unix 秒）。
    pub started_at_unix: u64,
    /// 最近一次更新时间（Unix 秒）。
    pub updated_at_unix: u64,
    /// 本次批次的全部计划项，顺序与请求一致。
    pub items: Vec<JournalItem>,
    /// 批次类型；旧版 M2 journal 没有该字段，按清理批次解码。
    #[serde(default)]
    pub kind: JournalKind,
    /// 需要向用户诚实说明的附加信息（例如已 bootout 的服务）。
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub notes: Vec<String>,
}

/// journal 批次类型。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, Default)]
#[serde(rename_all = "snake_case")]
pub enum JournalKind {
    /// 一键清理。
    #[default]
    Clean,
    /// 软件卸载。
    Uninstall,
}

/// journal 里的一条：计划 + 逐条执行与回滚记录。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct JournalItem {
    /// 对应请求里的 `finding_id`。
    pub finding_id: String,
    /// 原路径。
    pub path: PathBuf,
    /// 计划字节数。
    pub bytes: u64,
    /// 客户端声明的风险。
    pub risk: Risk,
    /// 请求的动作。
    pub action: CleanAction,
    /// 执行结果；尚未执行时为 `None`。
    pub apply_status: Option<ApplyStatus>,
    /// 实际落点。
    pub trashed_path: Option<PathBuf>,
    /// 跳过/失败原因。
    pub reason: Option<String>,
    /// 跳过原因的结构化分类（与结果里的同名字段一致）。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub skip_code: Option<ApplySkipCode>,
    /// 占用目标的进程名（与结果里的同名字段一致）。
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub blocking_processes: Vec<String>,
    /// 卸载类别；清理批次为 `None`。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub uninstall_category: Option<UninstallCategory>,
    /// 卸载时是否需要管理员权限；清理批次为 `false`。
    #[serde(default)]
    pub requires_admin: bool,
    /// 回滚结果；未回滚过为 `None`。
    pub rollback_status: Option<RollbackStatus>,
    /// 回滚跳过/失败原因。
    pub rollback_reason: Option<String>,
}

impl JournalItem {
    /// 由请求项生成一条尚未执行的计划项。
    #[must_use]
    pub fn planned(item: &ApplyItem) -> Self {
        Self {
            finding_id: item.finding_id.clone(),
            path: item.path.clone(),
            bytes: item.bytes,
            risk: item.risk,
            action: item.action,
            apply_status: None,
            trashed_path: None,
            reason: None,
            skip_code: None,
            blocking_processes: Vec::new(),
            uninstall_category: None,
            requires_admin: false,
            rollback_status: None,
            rollback_reason: None,
        }
    }
}
