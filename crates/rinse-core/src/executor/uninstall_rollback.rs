//! 卸载回滚：按 journal 逆序放回普通项，系统域项交给 Swift 提权放回。

use std::path::Path;

use crate::apply::{ApplyStatus, JournalItem, JournalKind, RollbackOutcome, RollbackStatus};
use crate::executor::checks;
use crate::executor::clock::Clock;
use crate::executor::uninstall::validate_home;
use crate::model::SCHEMA_VERSION;
use crate::scope;
use crate::uninstall_apply::{
    PrivilegedRestoreAction, RecordPrivilegedRollbackRequest, UninstallRollbackReport,
};
use crate::uninstall_model::UninstallCategory;
use crate::write_ports::{JournalStore, TrashMover};

/// 按 journal 逆序回滚普通项；系统域项交给 Swift 提权放回。
///
/// # Errors
///
/// `home`/`batch_id` 非法、journal 不可读或不是卸载批次时返回错误。
#[expect(
    clippy::too_many_arguments,
    reason = "回滚需要 home、批次、三个写端口与自身路径，拆结构只会增加调用噪音"
)]
pub fn rollback_uninstall(
    home: &Path,
    batch_id: &str,
    mover: &dyn TrashMover,
    journals: &dyn JournalStore,
    clock: &dyn Clock,
    self_bundle: Option<&Path>,
) -> Result<UninstallRollbackReport, String> {
    let home = validate_home(home)?;
    if !checks::is_valid_batch_id(batch_id) {
        return Err(format!("批次 id 非法：{batch_id}"));
    }
    let mut record = journals.read_batch(&home, batch_id)?;
    if record.kind != JournalKind::Uninstall {
        return Err(format!("批次 {batch_id} 不是卸载批次"));
    }

    let mut outcomes = Vec::new();
    let mut pending = Vec::new();
    let mut notes = Vec::new();
    for index in (0..record.items.len()).rev() {
        let item = &mut record.items[index];
        if item.apply_status != Some(ApplyStatus::Trashed)
            || item.rollback_status == Some(RollbackStatus::Restored)
        {
            continue;
        }
        let Some(trashed) = item.trashed_path.clone() else {
            continue;
        };
        if !checks::is_inside_trash(&home, &trashed) {
            item.rollback_status = Some(RollbackStatus::Skipped);
            item.rollback_reason = Some("废纸篓路径不可信，拒绝放回".to_owned());
            outcomes.push(rollback_outcome(item, RollbackStatus::Skipped));
            continue;
        }
        if scope::ensure_uninstall_target(&home, &item.path, self_bundle).is_err() {
            item.rollback_status = Some(RollbackStatus::Skipped);
            item.rollback_reason = Some("原路径已越出卸载安全域，拒绝放回".to_owned());
            outcomes.push(rollback_outcome(item, RollbackStatus::Skipped));
            continue;
        }
        if item.path.exists() {
            item.rollback_status = Some(RollbackStatus::Skipped);
            item.rollback_reason = Some("原路径已被重建，安全跳过（绝不覆盖）".to_owned());
            outcomes.push(rollback_outcome(item, RollbackStatus::Skipped));
            continue;
        }
        if item.requires_admin {
            pending.push(PrivilegedRestoreAction {
                item_id: item.finding_id.clone(),
                trashed_path: trashed,
                original_path: item.path.clone(),
            });
            continue;
        }
        match mover.restore_from_trash(&trashed, &item.path) {
            Ok(()) => {
                item.rollback_status = Some(RollbackStatus::Restored);
                item.rollback_reason = None;
                outcomes.push(rollback_outcome(item, RollbackStatus::Restored));
            }
            Err(err) => {
                item.rollback_status = Some(RollbackStatus::Failed);
                item.rollback_reason = Some(format!("放回失败：{err}"));
                outcomes.push(rollback_outcome(item, RollbackStatus::Failed));
            }
        }
    }

    if record.items.iter().any(|item| {
        matches!(
            item.uninstall_category,
            Some(UninstallCategory::SystemLaunchAgent | UninstallCategory::SystemLaunchDaemon)
        )
    }) {
        notes.push("文件已放回；已被 bootout 的后台服务需重新打开应用以恢复注册。".to_owned());
    }
    if record
        .items
        .iter()
        .any(|item| item.uninstall_category == Some(UninstallCategory::PkgReceipts))
    {
        notes.push("已 forget 的 pkg 安装回执无法自动恢复。".to_owned());
    }
    if !pending.is_empty() {
        notes.push("系统域文件需要一次管理员授权才能放回原路径。".to_owned());
    }
    notes.sort();
    notes.dedup();
    record.notes = notes.clone();
    record.updated_at_unix = clock.now_unix();
    journals.write_batch(&home, &record)?;

    Ok(UninstallRollbackReport {
        schema_version: SCHEMA_VERSION,
        batch_id: batch_id.to_owned(),
        completed_at_unix: clock.now_unix(),
        restored_count: count_status(&outcomes, RollbackStatus::Restored),
        skipped_count: count_status(&outcomes, RollbackStatus::Skipped),
        failed_count: count_status(&outcomes, RollbackStatus::Failed),
        outcomes,
        pending_privileged_restore: pending,
        notes,
    })
}

/// 合并 Swift 回报的系统域提权放回结果，写入同一份 journal 并返回更新后的回滚报告。
///
/// # Errors
///
/// `home`/`batch_id` 非法、journal 不可读或不属于卸载批次时返回错误。
pub fn record_privileged_rollback(
    request: &RecordPrivilegedRollbackRequest,
    journals: &dyn JournalStore,
    clock: &dyn Clock,
) -> Result<UninstallRollbackReport, String> {
    let home = validate_home(&request.home)?;
    if !checks::is_valid_batch_id(&request.batch_id) {
        return Err(format!("批次 id 非法：{}", request.batch_id));
    }
    let mut record = journals.read_batch(&home, &request.batch_id)?;
    if record.kind != JournalKind::Uninstall {
        return Err(format!("批次 {} 不是卸载批次", request.batch_id));
    }

    for outcome in &request.outcomes {
        let Some(item) = record
            .items
            .iter_mut()
            .find(|item| item.finding_id == outcome.item_id)
        else {
            continue;
        };
        item.rollback_status = Some(outcome.status);
        item.rollback_reason = outcome.reason.clone();
    }

    let mut outcomes = Vec::new();
    let mut pending = Vec::new();
    for item in record.items.iter().rev() {
        if item.apply_status != Some(ApplyStatus::Trashed) {
            continue;
        }
        if let Some(status) = item.rollback_status {
            outcomes.push(rollback_outcome(item, status));
        } else if item.requires_admin
            && let Some(trashed) = item.trashed_path.clone()
        {
            pending.push(PrivilegedRestoreAction {
                item_id: item.finding_id.clone(),
                trashed_path: trashed,
                original_path: item.path.clone(),
            });
        }
    }

    let mut notes: Vec<String> = record
        .notes
        .iter()
        .filter(|note| !pending.is_empty() || !note.contains("需要一次管理员授权"))
        .cloned()
        .collect();
    notes.sort();
    notes.dedup();
    record.notes = notes.clone();
    record.updated_at_unix = clock.now_unix();
    journals.write_batch(&home, &record)?;

    Ok(UninstallRollbackReport {
        schema_version: SCHEMA_VERSION,
        batch_id: request.batch_id.clone(),
        completed_at_unix: clock.now_unix(),
        restored_count: count_status(&outcomes, RollbackStatus::Restored),
        skipped_count: count_status(&outcomes, RollbackStatus::Skipped),
        failed_count: count_status(&outcomes, RollbackStatus::Failed),
        outcomes,
        pending_privileged_restore: pending,
        notes,
    })
}

fn rollback_outcome(item: &JournalItem, status: RollbackStatus) -> RollbackOutcome {
    RollbackOutcome {
        finding_id: item.finding_id.clone(),
        path: item.path.clone(),
        trashed_path: item.trashed_path.clone().unwrap_or_default(),
        status,
        reason: item.rollback_reason.clone(),
    }
}

fn count_status(items: &[RollbackOutcome], status: RollbackStatus) -> u64 {
    items.iter().filter(|item| item.status == status).count() as u64
}
