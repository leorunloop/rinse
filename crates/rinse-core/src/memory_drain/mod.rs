//! 内存释放（"排水"）的领域模型与纯逻辑：进程足迹聚合、系统进程隔离与趋势检测。
//!
//! 这一层不碰真实进程、不读文件、不发信号，因此可以完全离线单测。
//! 平台层（`rinse-macos`）把 `libproc` 采到的读数包成 [`RawProcessSample`] 交进来，
//! 规则层（`rinse-ai`）只消费这里产出的 [`MemoryDiagnosisSnapshot`]。
//!
//! 安全边界：本模块只做「归组、排序、给理由」，任何动作都必须由上层在用户确认后执行；
//! [`filter_drain_targets`] 是最后一道硬护栏——受保护的分组永远进不了可执行集合。

mod aggregate;
mod model;
mod trend;

pub use aggregate::{aggregate_process_groups, system_protected_reason};
pub use model::{
    DrainSafetyTier, DrainUserIntent, MemoryDiagnosisSnapshot, MemoryDrainAdvice,
    MemoryDrainSnapshotReport, MemoryGrowthSignal, MemoryProcessGroup, ProcessChildEntry,
    ProcessGroupKind, RawProcessSample, filter_drain_targets,
};
pub use trend::{
    MemoryTrendTracker, TREND_CAPACITY, TREND_STEP_SECONDS, TREND_TOP_LIMIT, attach_growth,
};
