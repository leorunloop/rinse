//! 内存释放用例：把内存读数、进程聚合与规则层建议串成一份可下发的报告。
//!
//! 只读：不退出进程、不写盘、不碰系统缓存。趋势数据由调用方（1 Hz 采样器或 C ABI 的
//! 进程内采样器）提供；没有趋势时就是一份瞬时快照，`growth` 字段全为 `null`。

use rinse_ai::drain::{HeuristicDrainPolicy, MemoryDrainPolicy};
use rinse_core::memory_drain::{MemoryDrainSnapshotReport, MemoryTrendTracker};

use crate::error::EngineError;

/// 生成一份内存诊断快照（含规则层建议）。
///
/// `trend` 为 `None` 时是瞬时快照：不读历史，因此所有分组都没有增长信号。
pub fn memory_drain_snapshot(
    trend: Option<&MemoryTrendTracker>,
) -> Result<MemoryDrainSnapshotReport, EngineError> {
    let snapshot = rinse_macos::memory_snapshot_with(trend)?;
    let advice = HeuristicDrainPolicy.advise(&snapshot, None);
    Ok(MemoryDrainSnapshotReport::new(
        snapshot.memory,
        snapshot.groups,
        advice,
    ))
}
