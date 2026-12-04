//! 清理用例：一键清理与撤销。
//!
//! 与扫描一样，这里只做「接线」：把平台的废纸篓与 journal 实现注入 core 的状态机，
//! 用例本身不含任何判断逻辑。CLI 与 C ABI 因此共用同一份行为。

use std::path::PathBuf;

use rinse_core::executor::{Clock, SystemClock, apply, rollback};
use rinse_core::{
    ApplyReport, ApplyRequest, JournalStore, PathUsageProbe, RollbackReport, RollbackRequest,
    TrashMover,
};
use rinse_macos::{FileJournalStore, FileSystemTrashMover, LibprocUsageProbe};

use crate::error::EngineError;

/// 执行一次一键清理：把请求里的项目逐一移入系统废纸篓。
///
/// 生产入口，使用真实废纸篓与真实 journal。
///
/// # Errors
///
/// 只有「整批未能开始」才返回错误（`home` 不健全、journal 落盘失败等）：
/// 此时保证零文件被改动。单条失败写进 `ApplyReport`，不会变成 `Err`。
pub fn apply_plan_items(request: &ApplyRequest) -> Result<ApplyReport, EngineError> {
    apply_with(
        request,
        &FileSystemTrashMover,
        &FileJournalStore,
        &LibprocUsageProbe,
        &SystemClock,
    )
}

/// 撤销一个批次：按 journal 逆序把文件放回原路径。
///
/// # Errors
///
/// `batch_id` 非法、journal 读不出来或 `home` 不健全时返回错误。
pub fn rollback_batch(request: &RollbackRequest) -> Result<RollbackReport, EngineError> {
    let home = validated_home(&request.home)?;
    let report = rollback(
        &RollbackRequest {
            home,
            batch_id: request.batch_id.clone(),
        },
        &FileSystemTrashMover,
        &FileJournalStore,
        &SystemClock,
    )
    .map_err(EngineError::Clean)?;
    Ok(report)
}

/// 可注入依赖的版本：测试与将来「演练模式」都用它。
///
/// # Errors
///
/// 同 [`apply_plan_items`]。
pub fn apply_with(
    request: &ApplyRequest,
    mover: &dyn TrashMover,
    journals: &dyn JournalStore,
    probe: &dyn PathUsageProbe,
    clock: &dyn Clock,
) -> Result<ApplyReport, EngineError> {
    let home = validated_home(&request.home)?;
    let normalized = ApplyRequest {
        home,
        scope_label: request.scope_label.clone(),
        allow_caution: request.allow_caution,
        items: request.items.clone(),
    };
    apply(&normalized, mover, journals, probe, clock).map_err(EngineError::Clean)
}

/// 撤销的可注入依赖版本。
///
/// # Errors
///
/// 同 [`rollback_batch`]。
pub fn rollback_with(
    request: &RollbackRequest,
    mover: &dyn TrashMover,
    journals: &dyn JournalStore,
    clock: &dyn Clock,
) -> Result<RollbackReport, EngineError> {
    let home = validated_home(&request.home)?;
    rollback(
        &RollbackRequest {
            home,
            batch_id: request.batch_id.clone(),
        },
        mover,
        journals,
        clock,
    )
    .map_err(EngineError::Clean)
}

/// 用例入口统一的 `home` 校验：必须绝对且健全。
fn validated_home(home: &std::path::Path) -> Result<PathBuf, EngineError> {
    crate::error::ensure_absolute_home(home)?;
    if !rinse_core::scope::is_sane_home(home) {
        return Err(EngineError::UnusableHome(home.to_path_buf()));
    }
    Ok(rinse_core::scope::normalize_lexical(home))
}
