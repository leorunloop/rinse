//! 软件卸载的执行与一次性提权契约（ABI 4）。
//!
//! 和清理契约一样，这里只描述数据形状；安全判断在
//! [`crate::executor::uninstall`]，真实废纸篓与 journal 在 `rinse-macos`，
//! 需要管理员权限的系统工具调用统一由 Swift `RinseBridge` 执行。

use std::path::PathBuf;

use serde::{Deserialize, Serialize};

use crate::apply::{ApplyOutcome, ApplyStatus, RollbackOutcome, RollbackStatus};
use crate::uninstall_model::{MatchConfidence, UninstallCategory};

/// 一条用户勾选、准备执行的卸载项。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct UninstallExecuteItem {
    /// 扫描结果里的稳定条目 id。
    pub item_id: String,
    /// 绝对路径。
    pub path: PathBuf,
    /// 扫描类别，用于决定是否走提权批次。
    pub category: UninstallCategory,
    /// 扫描时计算的字节数。
    pub bytes: u64,
    /// 是否需要管理员权限；系统域类别会被执行器强制视为需要提权。
    pub requires_admin: bool,
    /// 扫描置信度，原样回传给界面。
    pub confidence: MatchConfidence,
}

/// `apply_uninstall` 的请求体。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct UninstallApplyRequest {
    /// 允许域根。
    pub home: PathBuf,
    /// 给人看的范围说明（应用名等）。
    pub scope_label: String,
    /// 按界面顺序排列的待执行项。
    pub items: Vec<UninstallExecuteItem>,
    /// 需要 `pkgutil --forget` 的 `.pkg` 回执 id。
    #[serde(default)]
    pub pkg_receipt_ids: Vec<String>,
}

/// Rust 审定后交给 Swift **单次**管理员提权执行的白名单动作。
///
/// 跨语言只传这个枚举，不传自由 shell 字符串：Swift 侧只能按固定模板拼接。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case", tag = "action")]
pub enum PrivilegedAction {
    /// 系统级 LaunchAgent / LaunchDaemon：先 `bootout`，再移入废纸篓。
    BootoutAndTrashSystemPlist {
        /// 对应扫描条目 id。
        item_id: String,
        /// plist 绝对路径。
        path: PathBuf,
        /// 计划字节数。
        bytes: u64,
    },
    /// 系统域普通路径：直接移入当前用户的废纸篓。
    TrashSystemPath {
        /// 对应扫描条目 id。
        item_id: String,
        /// 绝对路径。
        path: PathBuf,
        /// 计划字节数。
        bytes: u64,
    },
    /// 让 `pkgutil` 忘记安装回执。
    ForgetPkgReceipt {
        /// 对应扫描条目 id。
        item_id: String,
        /// 回执 id。
        pkg_id: String,
        /// 回执 plist 路径（供 Swift 定位同目录的 `.bom`）。
        plist_path: PathBuf,
    },
}

/// 需要管理员权限放回的一条回滚动作。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct PrivilegedRestoreAction {
    /// 对应扫描条目 id。
    pub item_id: String,
    /// 当前在废纸篓里的路径。
    pub trashed_path: PathBuf,
    /// 原始路径。
    pub original_path: PathBuf,
}

/// 卸载执行报告。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct UninstallApplyReport {
    /// 恒为 [`crate::SCHEMA_VERSION`]。
    pub schema_version: u32,
    /// 批次 id；记录提权结果与回滚都要用它。
    pub batch_id: String,
    /// journal 路径。
    pub journal_path: PathBuf,
    /// 完成时间（Unix 秒）。
    pub completed_at_unix: u64,
    /// 已移入废纸篓的条数。
    pub trashed_count: u64,
    /// 已移入废纸篓的字节合计。
    pub trashed_bytes: u64,
    /// 跳过条数。
    pub skipped_count: u64,
    /// 失败条数。
    pub failed_count: u64,
    /// 逐条结果；待提权项在 `record_privileged` 回报后才会出现。
    pub outcomes: Vec<ApplyOutcome>,
    /// 等待 Swift 一次性提权执行的动作。
    pub pending_privileged: Vec<PrivilegedAction>,
    /// 用户级 LaunchAgent plist，提示桥接层先做 `launchctl bootout gui/<uid>`。
    pub user_launch_agent_plists: Vec<PathBuf>,
    /// 需要刷新 `cfprefsd` 的偏好 domain。
    pub preference_domains: Vec<String>,
}

/// Swift 回报的一条提权动作结果。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct PrivilegedOutcomeItem {
    /// 对应扫描条目 id；`ForgetPkgReceipt` 用 pkg id。
    pub item_id: String,
    /// 原路径。
    pub path: PathBuf,
    /// 执行状态。
    pub status: ApplyStatus,
    /// 实际移入的废纸篓路径（仅成功时有值）。
    pub trashed_path: Option<PathBuf>,
    /// 跳过/失败原因。
    pub reason: Option<String>,
}

/// `record_uninstall_privileged` 的请求体。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct RecordPrivilegedRequest {
    /// 允许域根。
    pub home: PathBuf,
    /// 批次 id。
    pub batch_id: String,
    /// 提权执行结果。
    pub outcomes: Vec<PrivilegedOutcomeItem>,
}

/// Swift 回报的一条提权回滚结果。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct PrivilegedRollbackOutcomeItem {
    /// 对应扫描条目 id。
    pub item_id: String,
    /// 原始路径。
    pub path: PathBuf,
    /// 放回前的废纸篓路径。
    pub trashed_path: PathBuf,
    /// 回滚状态。
    pub status: RollbackStatus,
    /// 跳过/失败原因。
    pub reason: Option<String>,
}

/// `record_uninstall_privileged_rollback` 的请求体。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct RecordPrivilegedRollbackRequest {
    /// 允许域根。
    pub home: PathBuf,
    /// 批次 id。
    pub batch_id: String,
    /// 提权放回结果。
    pub outcomes: Vec<PrivilegedRollbackOutcomeItem>,
}

/// 卸载回滚报告。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct UninstallRollbackReport {
    /// 恒为 [`crate::SCHEMA_VERSION`]。
    pub schema_version: u32,
    /// 被撤销的批次 id。
    pub batch_id: String,
    /// 完成时间（Unix 秒）。
    pub completed_at_unix: u64,
    /// 已放回条数。
    pub restored_count: u64,
    /// 跳过条数。
    pub skipped_count: u64,
    /// 失败条数。
    pub failed_count: u64,
    /// 普通权限项的逐条结果（逆序）。
    pub outcomes: Vec<RollbackOutcome>,
    /// 需要 Swift 一次性提权放回的系统域项。
    pub pending_privileged_restore: Vec<PrivilegedRestoreAction>,
    /// 诚实提示：已 bootout 的服务或已 forget 的 pkg 回执。
    pub notes: Vec<String>,
}

/// `scan_app_uninstall` 的 FFI 请求体。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct UninstallScanRequest {
    /// 允许域根。
    pub home: PathBuf,
    /// 目标 `.app` 的绝对路径。
    pub app_path: PathBuf,
}
