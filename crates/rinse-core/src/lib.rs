//! Rinse 的核心领域模型与纯逻辑。
//!
//! 这个 crate 不碰真实磁盘、不依赖 macOS API，因此可以在任何平台上单元测试。
//! 平台相关能力由 `rinse-macos` 通过 [`Walker`] 等 trait 注入。
//!
//! 数据流：`TargetSpec` → [`Walker`] → [`scan`] → [`build`] →
//! [`operations`]（只读渲染，M1 不执行任何写操作）。

#![forbid(unsafe_code)]

pub mod apply;
pub mod config;
pub mod executor;
pub mod memory_drain;
pub mod model;
pub mod pending_plan;
pub mod planner;
pub mod report;
pub mod scanner;
pub mod scope;
pub mod space;
pub mod telemetry;
pub mod text;
pub mod traits;
pub mod uninstall_apply;
pub mod uninstall_model;
pub mod write_ports;

pub use apply::{
    ApplyItem, ApplyOutcome, ApplyReport, ApplyRequest, ApplySkipCode, ApplyStatus, CleanAction,
    JournalItem, JournalRecord, RollbackOutcome, RollbackReport, RollbackRequest, RollbackStatus,
};
pub use config::{
    CONFIG_SCHEMA_VERSION, ConfigError, ConfigStore, DefaultPanelPreference, RinseConfig,
    ScheduleConfig, is_path_excluded, normalize_excluded_path,
};
pub use executor::operations;
pub use memory_drain::{
    DrainSafetyTier, DrainUserIntent, MemoryDiagnosisSnapshot, MemoryDrainAdvice,
    MemoryDrainSnapshotReport, MemoryGrowthSignal, MemoryProcessGroup, MemoryTrendTracker,
    ProcessChildEntry, ProcessGroupKind, RawProcessSample, aggregate_process_groups, attach_growth,
    filter_drain_targets, system_protected_reason,
};
pub use model::{
    Action, ChosenBy, DispatchTrace, EntryKind, FdaState, Finding, Operation, Panel, Plan,
    PressureLevel, Risk, SCHEMA_VERSION, ScanStats, SelectedItem, SkipNote, TargetId, WalkerKind,
    unix_now,
};
pub use pending_plan::{
    MIN_PENDING_FRESHNESS_HOURS, PENDING_PLAN_SCHEMA_VERSION, PendingPlanError,
    PendingPlanSnapshot, PendingPlanStore,
};
pub use planner::{MIB, PlanConfig, build};
pub use report::{
    CpuStat, CpuTicks, DiskStat, MemoryReport, MemoryStat, ResidueCategory, StatusReport,
    UninstallCandidate, UninstallReport,
};
pub use scanner::{MAX_CHILDREN_PER_TARGET, ScanOutcome, scan};
pub use space::{
    DEFAULT_LARGE_FILE_BYTES, DEFAULT_STALE_DAYS, DEFAULT_STALE_MIN_BYTES, ProtectedMatch,
    SpaceApplyCandidate, SpaceApplyReport, SpaceApplyRequest, SpaceBreadcrumbItem,
    SpaceChildrenPage, SpaceEntryDto, SpaceGuideTarget, SpaceNode, SpaceNodeKind, SpacePruneResult,
    SpaceScanProgress, SpaceScanScope, SpaceScanSnapshot, SpaceScanStartResponse, SpaceScanStatus,
    SpaceSessionFreeResponse, SpaceSliceKind, SpaceSlicePage, SpaceSliceQuery, SpaceSortBy,
    SpaceTagFlags, SpaceTree, SpaceVolumeSummary, guide_for_path, protected_match, query_slice,
};
pub use telemetry::{
    DiskIoStat, DiskIoTotals, NetworkStat, NetworkTotals, PowerStat, ProcessEntry, SystemInfo,
    bytes_per_second,
};
pub use traits::{
    ChildSummary, RiskOverride, TargetSpec, WalkError, WalkOptions, WalkSummary, Walker,
};
pub use uninstall_apply::{
    PrivilegedAction, PrivilegedOutcomeItem, PrivilegedRestoreAction,
    PrivilegedRollbackOutcomeItem, RecordPrivilegedRequest, RecordPrivilegedRollbackRequest,
    UninstallApplyReport, UninstallApplyRequest, UninstallExecuteItem, UninstallRollbackReport,
    UninstallScanRequest,
};
pub use uninstall_model::{
    AppSource, InstalledApp, MatchConfidence, OrphanGroup, OrphanScanReport, RunningAppProcess,
    UninstallCategory, UninstallItem, UninstallPlanReport, stable_id, stable_path_id,
};
pub use write_ports::{JournalStore, PathUsageProbe, TrashMover};
