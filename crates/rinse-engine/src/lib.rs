//! 用例层：把平台采集、选档规则与核心逻辑串成一个个完整的用例。
//!
//! CLI 与 C ABI 是同一组用例的两种协议外壳：它们只负责解析入参、调用这里的函数、
//! 把结果序列化出去，不直接依赖 `rinse-macos` 与 `rinse-ai`。同一个用例的行为因此
//! 只有一份实现，两个入口不会各改各的。
//!
//! 扫描用例全部只读；写路径只有 [`apply_plan_items`] 与 [`rollback_batch`] 两个
//! 清理用例，它们把落盘与废纸篓都委托给 `rinse-macos`。任何用例都不向 stdout / stderr 打印——
//! 降级与失败都通过返回值交给调用方决定怎么呈现。

#![forbid(unsafe_code)]

mod clean;
mod config;
mod dispatch;
mod error;
mod memory;
mod pending_plan;
mod scan;
mod space_insight_service;
mod space_service;
mod system;
mod uninstall;

pub use clean::{apply_plan_items, apply_with, rollback_batch, rollback_with};
pub use config::{
    LoadConfigRequest, ReviewRequest, SaveConfigRequest, load_config, review_clean,
    review_clean_input, save_config,
};
// 协议外壳（CLI / C ABI）只经由本层取契约类型：分层规则要求外壳不直接依赖 core。
pub use error::EngineError;
pub use memory::memory_drain_snapshot;
pub use pending_plan::{
    ScheduledScanOutcome, dismiss_pending_plan, load_pending_plan, run_scheduled_scan,
};
pub use rinse_ai::ApplyReviewInput;
pub use rinse_core::memory_drain::{
    MemoryDrainAdvice, MemoryDrainSnapshotReport, MemoryGrowthSignal, MemoryProcessGroup,
    MemoryTrendTracker, ProcessGroupKind,
};
pub use rinse_core::space::{
    SpaceApfsSnapshot, SpaceApplyCandidate, SpaceApplyReport, SpaceApplyRequest,
    SpaceBreadcrumbItem, SpaceChildrenPage, SpaceDuplicateGroup, SpaceDuplicatePage,
    SpaceDuplicateProgress, SpaceDuplicateSnapshot, SpaceDuplicateStage, SpaceDuplicateStatus,
    SpaceEntryDto, SpaceGuideTarget, SpaceInsightReport, SpaceNode, SpaceNodeKind,
    SpacePruneResult, SpaceScanProgress, SpaceScanScope, SpaceScanSnapshot, SpaceScanStartResponse,
    SpaceScanStatus, SpaceSessionFreeResponse, SpaceSliceKind, SpaceSlicePage, SpaceSliceQuery,
    SpaceSnapshotKind, SpaceSnapshotReport, SpaceSortBy, SpaceTagFlags, SpaceVolumeSummary,
};
pub use rinse_core::{
    AppSource, ApplyItem, ApplyOutcome, ApplyReport, ApplyRequest, ApplySkipCode, ApplyStatus,
    CleanAction, ConfigError, ConfigStore, DefaultPanelPreference, InstalledApp, MatchConfidence,
    OrphanGroup, OrphanScanReport, PendingPlanSnapshot, PrivilegedAction, PrivilegedOutcomeItem,
    PrivilegedRestoreAction, PrivilegedRollbackOutcomeItem, RecordPrivilegedRequest,
    RecordPrivilegedRollbackRequest, RinseConfig, RollbackOutcome, RollbackReport, RollbackRequest,
    RollbackStatus, RunningAppProcess, ScheduleConfig, UninstallApplyReport, UninstallApplyRequest,
    UninstallCategory, UninstallExecuteItem, UninstallItem, UninstallPlanReport,
    UninstallRollbackReport, UninstallScanRequest,
};
pub use rinse_macos::PlatformError;
pub use scan::{PanelChoice, ScanRequest, WalkerChoice, plan_scan};
pub use space_insight_service::{get_space_insight, list_space_snapshots};
pub use space_service::{
    apply_space_nodes, apply_space_nodes_with, cancel_space_duplicates, cancel_space_scan,
    free_space_session, list_space_children, poll_space_duplicates, poll_space_scan,
    prune_space_nodes, query_space_slice, start_space_duplicates, start_space_scan,
};
pub use system::{
    LiveSample, LiveSampler, MIN_CPU_WINDOW, UninstallTarget, current_home, memory_report, status,
    status_with_cpu, uninstall_report,
};
pub use uninstall::{
    apply_uninstall, apply_uninstall_with, list_installed_apps, record_uninstall_privileged,
    record_uninstall_privileged_rollback, record_uninstall_privileged_rollback_with,
    record_uninstall_privileged_with, rollback_uninstall, rollback_uninstall_with,
    scan_app_uninstall, scan_orphan_residues,
};
