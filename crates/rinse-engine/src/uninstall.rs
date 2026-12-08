//! 软件卸载的只读用例：已安装应用列表、单应用彻底卸载计划、孤立残留扫描。
//!
//! 阶段 1 不写盘、不调用 FFI；协议外壳只需经由本层取契约对象。

use std::path::Path;

use rinse_core::{InstalledApp, OrphanScanReport, UninstallPlanReport};
use rinse_macos::{AppRoots, UninstallRoots};

use crate::error::{EngineError, ensure_absolute_home};

/// 枚举第三方已安装应用。
pub fn list_installed_apps(home: &Path) -> Result<Vec<InstalledApp>, EngineError> {
    ensure_absolute_home(home)?;
    let roots = AppRoots::defaults(home);
    Ok(rinse_macos::list_installed_apps(&roots))
}

/// 扫描一个 `.app` 的彻底卸载计划（只读）。
pub fn scan_app_uninstall(
    app_path: &Path,
    home: &Path,
) -> Result<UninstallPlanReport, EngineError> {
    ensure_absolute_home(home)?;
    if !app_path.is_absolute() {
        return Err(EngineError::RelativePath(app_path.to_path_buf()));
    }
    let self_bundle = rinse_macos::self_bundle_path();
    rinse_core::scope::ensure_uninstall_target(home, app_path, self_bundle.as_deref())
        .map_err(|err| EngineError::UninstallScope(err.to_string()))?;
    let roots = UninstallRoots::defaults(home);
    Ok(rinse_macos::scan_app_uninstall(app_path, home, &roots)?)
}

/// 扫描孤立残留（只读、默认全不勾选）。
pub fn scan_orphan_residues(home: &Path) -> Result<OrphanScanReport, EngineError> {
    ensure_absolute_home(home)?;
    let roots = UninstallRoots::defaults(home);
    Ok(rinse_macos::scan_orphans(home, &roots))
}

/// 执行一次卸载：普通项直接移入废纸篓，系统域项返回给 Swift 一次性提权。
///
/// # Errors
///
/// 只有整批无法开始（home 不健全、journal 落盘失败）才返回错误；单条失败写进报告。
pub fn apply_uninstall(
    request: &rinse_core::UninstallApplyRequest,
) -> Result<rinse_core::UninstallApplyReport, EngineError> {
    let self_bundle = rinse_macos::self_bundle_path();
    apply_uninstall_with(
        request,
        &rinse_macos::FileSystemTrashMover,
        &rinse_macos::FileJournalStore,
        &rinse_core::executor::SystemClock,
        self_bundle.as_deref(),
    )
}

/// 可注入依赖的卸载执行入口。
///
/// # Errors
///
/// 同 [`apply_uninstall`]。
pub fn apply_uninstall_with(
    request: &rinse_core::UninstallApplyRequest,
    mover: &dyn rinse_core::TrashMover,
    journals: &dyn rinse_core::JournalStore,
    clock: &dyn rinse_core::executor::Clock,
    self_bundle: Option<&std::path::Path>,
) -> Result<rinse_core::UninstallApplyReport, EngineError> {
    let mut normalized = request.clone();
    normalized.home = prepare_home(&request.home)?;
    rinse_core::executor::apply_uninstall(&normalized, mover, journals, clock, self_bundle)
        .map_err(EngineError::Uninstall)
}

/// 合并 Swift 回报的一次性提权结果。
///
/// # Errors
///
/// home/batch 非法或 journal 不可读时返回错误。
pub fn record_uninstall_privileged(
    request: &rinse_core::RecordPrivilegedRequest,
) -> Result<rinse_core::UninstallApplyReport, EngineError> {
    record_uninstall_privileged_with(
        request,
        &rinse_macos::FileJournalStore,
        &rinse_core::executor::SystemClock,
    )
}

/// 可注入依赖的提权结果回写入口。
///
/// # Errors
///
/// 同 [`record_uninstall_privileged`]。
pub fn record_uninstall_privileged_with(
    request: &rinse_core::RecordPrivilegedRequest,
    journals: &dyn rinse_core::JournalStore,
    clock: &dyn rinse_core::executor::Clock,
) -> Result<rinse_core::UninstallApplyReport, EngineError> {
    let mut normalized = request.clone();
    normalized.home = prepare_home(&request.home)?;
    rinse_core::executor::record_privileged(&normalized, journals, clock)
        .map_err(EngineError::Uninstall)
}

/// 逆序撤销一次卸载。
///
/// # Errors
///
/// home/batch 非法、journal 不可读或批次类型不匹配时返回错误。
pub fn rollback_uninstall(
    home: &Path,
    batch_id: &str,
) -> Result<rinse_core::UninstallRollbackReport, EngineError> {
    let self_bundle = rinse_macos::self_bundle_path();
    rollback_uninstall_with(
        home,
        batch_id,
        &rinse_macos::FileSystemTrashMover,
        &rinse_macos::FileJournalStore,
        &rinse_core::executor::SystemClock,
        self_bundle.as_deref(),
    )
}

/// 可注入依赖的卸载回滚入口。
///
/// # Errors
///
/// 同 [`rollback_uninstall`]。
#[expect(
    clippy::too_many_arguments,
    reason = "与 core 回滚一样需要 home、批次、三个写端口与自身路径"
)]
pub fn rollback_uninstall_with(
    home: &Path,
    batch_id: &str,
    mover: &dyn rinse_core::TrashMover,
    journals: &dyn rinse_core::JournalStore,
    clock: &dyn rinse_core::executor::Clock,
    self_bundle: Option<&std::path::Path>,
) -> Result<rinse_core::UninstallRollbackReport, EngineError> {
    let home = prepare_home(home)?;
    rinse_core::executor::rollback_uninstall(&home, batch_id, mover, journals, clock, self_bundle)
        .map_err(EngineError::Uninstall)
}

/// 合并 Swift 回报的系统域提权放回结果。
///
/// # Errors
///
/// home/batch 非法、journal 不可读或批次类型不匹配时返回错误。
pub fn record_uninstall_privileged_rollback(
    request: &rinse_core::RecordPrivilegedRollbackRequest,
) -> Result<rinse_core::UninstallRollbackReport, EngineError> {
    record_uninstall_privileged_rollback_with(
        request,
        &rinse_macos::FileJournalStore,
        &rinse_core::executor::SystemClock,
    )
}

/// 可注入依赖的提权放回结果回写入口。
///
/// # Errors
///
/// 同 [`record_uninstall_privileged_rollback`]。
pub fn record_uninstall_privileged_rollback_with(
    request: &rinse_core::RecordPrivilegedRollbackRequest,
    journals: &dyn rinse_core::JournalStore,
    clock: &dyn rinse_core::executor::Clock,
) -> Result<rinse_core::UninstallRollbackReport, EngineError> {
    let mut normalized = request.clone();
    normalized.home = prepare_home(&request.home)?;
    rinse_core::executor::record_privileged_rollback(&normalized, journals, clock)
        .map_err(EngineError::Uninstall)
}

fn prepare_home(home: &Path) -> Result<std::path::PathBuf, EngineError> {
    ensure_absolute_home(home)?;
    if !rinse_core::scope::is_sane_home(home) {
        return Err(EngineError::UnusableHome(home.to_path_buf()));
    }
    Ok(rinse_core::scope::normalize_lexical(home))
}
