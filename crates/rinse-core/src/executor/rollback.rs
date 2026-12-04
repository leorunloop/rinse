//! `rollback`：按 journal **逆序**把文件放回原路径。
//!
//! 为什么必须逆序：正序放回时，父目录可能先于子项恢复，随后子项写回时
//! 父目录里已经有同名内容，容易撞车。逆序与执行顺序严格相反，
//! 恢复出来的目录结构才会和清理前一模一样。
//!
//! 绝不覆盖：原路径若已被应用重建（`重新扫描` 之后很常见），那一项安全跳过并记原因。

use std::path::{Path, PathBuf};

use crate::apply::{
    ApplyStatus, JournalItem, JournalRecord, RollbackOutcome, RollbackReport, RollbackRequest,
    RollbackStatus,
};
use crate::executor::checks::{is_inside_trash, is_valid_batch_id};
use crate::executor::clock::Clock;
use crate::model::SCHEMA_VERSION;
use crate::write_ports::{JournalStore, TrashMover};

/// 撤销一个批次。
///
/// # Errors
///
/// `home` 不健全、`batch_id` 非法（可能是路径穿越）、journal 读不出来，或
/// 批次尚未结束到可以回滚的状态。
pub fn rollback(
    request: &RollbackRequest,
    mover: &dyn TrashMover,
    journals: &dyn JournalStore,
    clock: &dyn Clock,
) -> Result<RollbackReport, String> {
    let home = validate(request)?;
    let mut record = journals
        .read_batch(&home, &request.batch_id)
        .map_err(|err| format!("无法读取清理日志：{err}"))?;

    let planned = record.items.clone();
    let outcomes = restore_all(&home, &planned, mover, journals, &mut record);

    record.updated_at_unix = clock.now_unix();
    // 回滚结果也要落盘：下一步用户可能再点一次撤销，日志必须反映真实状态。
    journals.write_batch(&home, &record)?;

    Ok(build_report(&request.batch_id, outcomes, clock.now_unix()))
}

fn validate(request: &RollbackRequest) -> Result<PathBuf, String> {
    if !is_valid_batch_id(&request.batch_id) {
        return Err(format!("批次 id 非法，拒绝读取：{}", request.batch_id));
    }
    let home = crate::scope::normalize_lexical(&request.home);
    if !crate::scope::is_sane_home(&home) {
        return Err(format!("允许域根不健全，拒绝回滚：{}", home.display()));
    }
    Ok(home)
}

/// 逆序遍历 journal，只处理「已移出且有落点」的条目。
fn restore_all(
    home: &Path,
    planned: &[JournalItem],
    mover: &dyn TrashMover,
    journals: &dyn JournalStore,
    mutable: &mut JournalRecord,
) -> Vec<RollbackOutcome> {
    let restoreable: Vec<usize> = planned
        .iter()
        .enumerate()
        .filter(|(_, item)| is_restoreable(item))
        .map(|(index, _)| index)
        .collect();

    let mut outcomes = Vec::with_capacity(restoreable.len());
    // `.rev()`：最后移出的最先放回。
    for index in restoreable.into_iter().rev() {
        let Some(item) = planned.get(index) else {
            continue;
        };
        let outcome = restore_one(home, item, mover);
        mirror(mutable, index, &outcome);
        if let Err(err) = journals.write_batch(home, mutable) {
            outcomes.push(RollbackOutcome {
                reason: Some(format!("本条已处理，但清理日志写入失败：{err}")),
                ..outcome
            });
            continue;
        }
        outcomes.push(outcome);
    }
    outcomes
}

/// 只有真正移出过的条目才谈得上放回。
fn is_restoreable(item: &JournalItem) -> bool {
    item.apply_status == Some(ApplyStatus::Trashed) && item.trashed_path.is_some()
}

/// 放回一条：三项校验（废纸篓内、原路径仍不存在、落点仍存在）后才动手。
fn restore_one(home: &Path, item: &JournalItem, mover: &dyn TrashMover) -> RollbackOutcome {
    let Some(trashed) = item.trashed_path.clone() else {
        return outcome(
            item,
            item.path.clone(),
            RollbackStatus::Skipped,
            "没有记录落点",
        );
    };

    // Journal 是从磁盘读回来的，可能被外部改动。动手前必须重新确认
    // 原路径仍在健全的 `$HOME` 之内——否则一个被篡改的 journal
    // 就能把任意路径写回 `$HOME` 之外，那是比误删更严重的问题。
    if let Err(err) = crate::scope::ensure_under_home(home, &item.path) {
        return outcome(
            item,
            trashed,
            RollbackStatus::Skipped,
            &format!("日志里的原路径已越出允许域，拒绝放回：{err}"),
        );
    }
    if !is_inside_trash(home, &trashed) {
        return outcome(
            item,
            trashed,
            RollbackStatus::Skipped,
            "落点不在本机废纸篓内，拒绝放回",
        );
    }
    // 用 `symlink_metadata`，与下面原路径的检查方式保持一致：
    // `exists()` 会跟随符号链接，悬空链接会被误判成「已不存在」而跳过。
    if std::fs::symlink_metadata(&trashed).is_err() {
        return outcome(
            item,
            trashed,
            RollbackStatus::Skipped,
            "废纸篓里已找不到该条目（可能已被清空）",
        );
    }
    // 原路径已被应用重建时**绝不覆盖**：宁可少恢复一项，也不能把用户的新数据盖掉。
    if std::fs::symlink_metadata(&item.path).is_ok() {
        return outcome(
            item,
            trashed,
            RollbackStatus::Skipped,
            "原路径已被重新创建，未覆盖",
        );
    }

    match mover.restore_from_trash(&trashed, &item.path) {
        Ok(()) => outcome(item, trashed, RollbackStatus::Restored, ""),
        Err(err) => outcome(
            item,
            trashed,
            RollbackStatus::Failed,
            &format!("无法放回原路径：{err}"),
        ),
    }
}

fn outcome(
    item: &JournalItem,
    trashed_path: PathBuf,
    status: RollbackStatus,
    reason: &str,
) -> RollbackOutcome {
    RollbackOutcome {
        finding_id: item.finding_id.clone(),
        path: item.path.clone(),
        trashed_path,
        status,
        reason: if reason.is_empty() {
            None
        } else {
            Some(reason.to_owned())
        },
    }
}

fn mirror(record: &mut JournalRecord, index: usize, outcome: &RollbackOutcome) {
    let Some(item) = record.items.get_mut(index) else {
        return;
    };
    item.rollback_status = Some(outcome.status);
    item.rollback_reason = outcome.reason.clone();
}

fn build_report(batch_id: &str, outcomes: Vec<RollbackOutcome>, now: u64) -> RollbackReport {
    RollbackReport {
        schema_version: SCHEMA_VERSION,
        batch_id: batch_id.to_owned(),
        completed_at_unix: now,
        restored_count: outcomes
            .iter()
            .filter(|o| o.status == RollbackStatus::Restored)
            .count() as u64,
        skipped_count: outcomes
            .iter()
            .filter(|o| o.status == RollbackStatus::Skipped)
            .count() as u64,
        failed_count: outcomes
            .iter()
            .filter(|o| o.status == RollbackStatus::Failed)
            .count() as u64,
        outcomes,
    }
}
