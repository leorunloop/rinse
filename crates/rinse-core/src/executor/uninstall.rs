//! 软件卸载的两段式执行与逆序回滚。
//!
//! 普通权限项由 Rust 直接移入废纸篓；系统域项只做完全部安全复验后打包成
//! [`PrivilegedAction`]，交给 Swift 在**一次**管理员授权里执行。

use std::path::{Path, PathBuf};

use crate::apply::{
    ApplyOutcome, ApplySkipCode, ApplyStatus, CleanAction, JournalItem, JournalKind, JournalRecord,
};
use crate::executor::checks::{self, ItemCheck};
use crate::executor::clock::Clock;
use crate::model::{Risk, SCHEMA_VERSION};
use crate::scope;
use crate::uninstall_apply::{
    PrivilegedAction, RecordPrivilegedRequest, UninstallApplyReport, UninstallApplyRequest,
    UninstallExecuteItem,
};
use crate::uninstall_model::UninstallCategory;
use crate::write_ports::{JournalStore, TrashMover};

/// 执行一次卸载：先写 journal，再分流普通项与待提权项。
///
/// # Errors
///
/// `home` 不健全、批次 id 非法或 journal 首次落盘失败时返回错误；此时零文件被改动。
pub fn apply_uninstall(
    request: &UninstallApplyRequest,
    mover: &dyn TrashMover,
    journals: &dyn JournalStore,
    clock: &dyn Clock,
    self_bundle: Option<&Path>,
) -> Result<UninstallApplyReport, String> {
    let home = validate_home(&request.home)?;
    let now = clock.now_unix();
    let batch_id = crate::executor::make_batch_id(now);
    let mut record = new_record(request, &batch_id, now);
    let journal_path = journals
        .write_batch(&home, &record)
        .map_err(|err| format!("无法写入卸载日志，已中止（未移动任何文件）：{err}"))?;

    let mut seen = Vec::with_capacity(request.items.len());
    let mut outcomes = Vec::new();
    let mut pending = Vec::new();
    let mut user_agents = Vec::new();
    let mut domains = Vec::new();

    for (index, item) in request.items.iter().enumerate() {
        match precheck(&home, item, self_bundle, &seen) {
            Err(outcome) => {
                mirror(&mut record, index, &outcome);
                persist(journals, &home, &mut record, clock, &mut outcomes, outcome);
            }
            Ok(path) => {
                seen.push(path.clone());
                let requires_admin = item.requires_admin || item.category.is_system();
                if item.category == UninstallCategory::LaunchAgent {
                    user_agents.push(path.clone());
                }
                if let Some(domain) = preference_domain(&path, item.category) {
                    domains.push(domain);
                }
                if requires_admin {
                    pending.push(privileged_action(item, path, &request.pkg_receipt_ids));
                    continue;
                }
                let outcome = match mover.move_to_trash(&path) {
                    Ok(trashed) => ApplyOutcome {
                        finding_id: item.item_id.clone(),
                        path: path.clone(),
                        status: ApplyStatus::Trashed,
                        bytes: item.bytes,
                        trashed_path: Some(trashed),
                        reason: None,
                        skip_code: None,
                        blocking_processes: Vec::new(),
                    },
                    Err(err) => failed(item, &path, format!("无法移入废纸篓：{err}")),
                };
                mirror(&mut record, index, &outcome);
                persist(journals, &home, &mut record, clock, &mut outcomes, outcome);
            }
        }
    }
    record.updated_at_unix = clock.now_unix();
    journals.write_batch(&home, &record)?;
    user_agents.sort();
    user_agents.dedup();
    domains.sort();
    domains.dedup();
    Ok(build_report(
        &batch_id,
        &journal_path,
        outcomes,
        pending,
        user_agents,
        domains,
        clock.now_unix(),
    ))
}

/// 合并 Swift 回报的一次性提权结果，并返回更新后的完整报告。
///
/// # Errors
///
/// `home`/`batch_id` 非法、journal 不可读或不属于卸载批次时返回错误。
pub fn record_privileged(
    request: &RecordPrivilegedRequest,
    journals: &dyn JournalStore,
    clock: &dyn Clock,
) -> Result<UninstallApplyReport, String> {
    let home = validate_home(&request.home)?;
    if !checks::is_valid_batch_id(&request.batch_id) {
        return Err(format!("批次 id 非法：{}", request.batch_id));
    }
    let mut record = journals.read_batch(&home, &request.batch_id)?;
    if record.kind != JournalKind::Uninstall {
        return Err(format!("批次 {} 不是卸载批次", request.batch_id));
    }

    for outcome in &request.outcomes {
        let item = record
            .items
            .iter_mut()
            .find(|item| item.finding_id == outcome.item_id);
        let Some(item) = item else { continue };
        item.apply_status = Some(outcome.status);
        item.trashed_path = outcome.trashed_path.clone();
        item.reason = outcome.reason.clone();
    }
    record.updated_at_unix = clock.now_unix();
    let journal_path = journals.write_batch(&home, &record)?;

    let mut outcomes = Vec::new();
    let mut pending = Vec::new();
    let mut user_agents = Vec::new();
    let mut domains = Vec::new();
    for item in &record.items {
        if let Some(status) = item.apply_status {
            outcomes.push(outcome_from_journal(item, status));
        }
        if item.requires_admin
            && item.apply_status.is_none()
            && let Some(category) = item.uninstall_category
        {
            pending.push(action_from_journal(item, category));
        }
        if item.uninstall_category == Some(UninstallCategory::LaunchAgent) {
            user_agents.push(item.path.clone());
        }
        if let Some(category) = item.uninstall_category
            && let Some(domain) = preference_domain(&item.path, category)
        {
            domains.push(domain);
        }
    }
    user_agents.sort();
    user_agents.dedup();
    domains.sort();
    domains.dedup();
    Ok(build_report(
        &request.batch_id,
        &journal_path,
        outcomes,
        pending,
        user_agents,
        domains,
        clock.now_unix(),
    ))
}

#[expect(
    clippy::result_large_err,
    reason = "跳过原因是完整契约结果，直接复用 ApplyOutcome 比再包一层更清晰"
)]
fn precheck(
    home: &Path,
    item: &UninstallExecuteItem,
    self_bundle: Option<&Path>,
    seen: &[PathBuf],
) -> Result<PathBuf, ApplyOutcome> {
    let normalized =
        scope::ensure_uninstall_target(home, &item.path, self_bundle).map_err(|err| {
            skipped(
                item,
                ApplySkipCode::OutOfScope,
                format!("越出卸载安全域：{err}"),
            )
        })?;
    if let ItemCheck::Skip(skip) = checks::check_exists_and_not_symlink(&normalized) {
        return Err(skip_outcome(item, skip));
    }
    if let ItemCheck::Skip(skip) = checks::check_same_device(home, &normalized) {
        return Err(skip_outcome(item, skip));
    }
    if let ItemCheck::Skip(skip) = checks::check_within_batch(seen, &normalized) {
        return Err(skip_outcome(item, skip));
    }
    if seen
        .iter()
        .any(|accepted| accepted.starts_with(&normalized))
    {
        return Err(skipped(
            item,
            ApplySkipCode::DuplicateOrNested,
            "子路径已在本批次移出，父路径不再重复处理".to_owned(),
        ));
    }
    Ok(normalized)
}

fn new_record(request: &UninstallApplyRequest, batch_id: &str, now: u64) -> JournalRecord {
    JournalRecord {
        schema_version: SCHEMA_VERSION,
        batch_id: batch_id.to_owned(),
        scope_label: request.scope_label.clone(),
        allow_caution: true,
        started_at_unix: now,
        updated_at_unix: now,
        items: request
            .items
            .iter()
            .map(|item| JournalItem {
                finding_id: item.item_id.clone(),
                path: item.path.clone(),
                bytes: item.bytes,
                risk: Risk::Safe,
                action: CleanAction::MoveToTrash,
                apply_status: None,
                trashed_path: None,
                reason: None,
                skip_code: None,
                blocking_processes: Vec::new(),
                uninstall_category: Some(item.category),
                requires_admin: item.requires_admin || item.category.is_system(),
                rollback_status: None,
                rollback_reason: None,
            })
            .collect(),
        kind: JournalKind::Uninstall,
        notes: Vec::new(),
    }
}

#[expect(
    clippy::too_many_arguments,
    reason = "持久化需要 journal、home、record、clock、结果集与本条结果"
)]
fn persist(
    journals: &dyn JournalStore,
    home: &Path,
    record: &mut JournalRecord,
    clock: &dyn Clock,
    outcomes: &mut Vec<ApplyOutcome>,
    outcome: ApplyOutcome,
) {
    record.updated_at_unix = clock.now_unix();
    if let Err(err) = journals.write_batch(home, record) {
        outcomes.push(ApplyOutcome {
            reason: Some(format!("本条已处理，但卸载日志写入失败：{err}")),
            ..outcome
        });
        return;
    }
    outcomes.push(outcome);
}

fn mirror(record: &mut JournalRecord, index: usize, outcome: &ApplyOutcome) {
    let Some(item) = record.items.get_mut(index) else {
        return;
    };
    item.apply_status = Some(outcome.status);
    item.trashed_path = outcome.trashed_path.clone();
    item.reason = outcome.reason.clone();
    item.skip_code = outcome.skip_code;
}

fn base(item: &UninstallExecuteItem) -> ApplyOutcome {
    ApplyOutcome {
        finding_id: item.item_id.clone(),
        path: item.path.clone(),
        status: ApplyStatus::Skipped,
        bytes: item.bytes,
        trashed_path: None,
        reason: None,
        skip_code: None,
        blocking_processes: Vec::new(),
    }
}

fn skipped(item: &UninstallExecuteItem, code: ApplySkipCode, reason: String) -> ApplyOutcome {
    ApplyOutcome {
        status: ApplyStatus::Skipped,
        reason: Some(reason),
        skip_code: Some(code),
        ..base(item)
    }
}

fn skip_outcome(item: &UninstallExecuteItem, skip: checks::SkipReason) -> ApplyOutcome {
    ApplyOutcome {
        status: ApplyStatus::Skipped,
        reason: Some(skip.reason),
        skip_code: Some(skip.code),
        blocking_processes: skip.blocking_processes,
        ..base(item)
    }
}

fn failed(item: &UninstallExecuteItem, path: &Path, reason: String) -> ApplyOutcome {
    ApplyOutcome {
        path: path.to_path_buf(),
        status: ApplyStatus::Failed,
        reason: Some(reason),
        ..base(item)
    }
}

fn privileged_action(
    item: &UninstallExecuteItem,
    path: PathBuf,
    pkg_receipt_ids: &[String],
) -> PrivilegedAction {
    if item.category == UninstallCategory::PkgReceipts {
        let stem = path
            .file_stem()
            .and_then(|s| s.to_str())
            .unwrap_or_default();
        let pkg_id = pkg_receipt_ids
            .iter()
            .find(|id| id.as_str() == stem)
            .cloned()
            .unwrap_or_else(|| stem.to_owned());
        return PrivilegedAction::ForgetPkgReceipt {
            item_id: item.item_id.clone(),
            pkg_id,
            plist_path: path,
        };
    }
    if matches!(
        item.category,
        UninstallCategory::SystemLaunchAgent | UninstallCategory::SystemLaunchDaemon
    ) {
        PrivilegedAction::BootoutAndTrashSystemPlist {
            item_id: item.item_id.clone(),
            path,
            bytes: item.bytes,
        }
    } else {
        PrivilegedAction::TrashSystemPath {
            item_id: item.item_id.clone(),
            path,
            bytes: item.bytes,
        }
    }
}

fn action_from_journal(item: &JournalItem, category: UninstallCategory) -> PrivilegedAction {
    if category == UninstallCategory::PkgReceipts {
        let pkg_id = item
            .path
            .file_stem()
            .and_then(|s| s.to_str())
            .unwrap_or_default()
            .to_owned();
        return PrivilegedAction::ForgetPkgReceipt {
            item_id: item.finding_id.clone(),
            pkg_id,
            plist_path: item.path.clone(),
        };
    }
    if matches!(
        category,
        UninstallCategory::SystemLaunchAgent | UninstallCategory::SystemLaunchDaemon
    ) {
        PrivilegedAction::BootoutAndTrashSystemPlist {
            item_id: item.finding_id.clone(),
            path: item.path.clone(),
            bytes: item.bytes,
        }
    } else {
        PrivilegedAction::TrashSystemPath {
            item_id: item.finding_id.clone(),
            path: item.path.clone(),
            bytes: item.bytes,
        }
    }
}

fn outcome_from_journal(item: &JournalItem, status: ApplyStatus) -> ApplyOutcome {
    ApplyOutcome {
        finding_id: item.finding_id.clone(),
        path: item.path.clone(),
        status,
        bytes: item.bytes,
        trashed_path: item.trashed_path.clone(),
        reason: item.reason.clone(),
        skip_code: item.skip_code,
        blocking_processes: item.blocking_processes.clone(),
    }
}

fn preference_domain(path: &Path, category: UninstallCategory) -> Option<String> {
    if !matches!(
        category,
        UninstallCategory::Preferences
            | UninstallCategory::PreferencesByHost
            | UninstallCategory::SyncedPreferences
    ) {
        return None;
    }
    let stem = path.file_stem()?.to_str()?;
    let domain = if category == UninstallCategory::PreferencesByHost {
        stem.rsplit_once('.').map_or(stem, |(domain, _)| domain)
    } else {
        stem
    };
    (!domain.is_empty()).then(|| domain.to_owned())
}

pub(super) fn validate_home(home: &Path) -> Result<PathBuf, String> {
    let normalized = scope::normalize_lexical(home);
    if !normalized.is_absolute() || !scope::is_sane_home(&normalized) {
        return Err(format!("允许域根不健全：{}", home.display()));
    }
    Ok(normalized)
}

#[expect(clippy::too_many_arguments, reason = "报告字段就是契约字段")]
fn build_report(
    batch_id: &str,
    journal_path: &Path,
    outcomes: Vec<ApplyOutcome>,
    pending_privileged: Vec<PrivilegedAction>,
    user_launch_agent_plists: Vec<PathBuf>,
    preference_domains: Vec<String>,
    now: u64,
) -> UninstallApplyReport {
    let trashed: Vec<&ApplyOutcome> = outcomes
        .iter()
        .filter(|outcome| outcome.status == ApplyStatus::Trashed)
        .collect();
    UninstallApplyReport {
        schema_version: SCHEMA_VERSION,
        batch_id: batch_id.to_owned(),
        journal_path: journal_path.to_path_buf(),
        completed_at_unix: now,
        trashed_count: trashed.len() as u64,
        trashed_bytes: trashed
            .iter()
            .fold(0_u64, |sum, item| sum.saturating_add(item.bytes)),
        skipped_count: outcomes
            .iter()
            .filter(|outcome| outcome.status == ApplyStatus::Skipped)
            .count() as u64,
        failed_count: outcomes
            .iter()
            .filter(|outcome| outcome.status == ApplyStatus::Failed)
            .count() as u64,
        outcomes,
        pending_privileged,
        user_launch_agent_plists,
        preference_domains,
    }
}
