//! 卸载执行器：5 项复验、两段分流、提权结果合并与逆序回滚。

#[path = "executor_support/mod.rs"]
mod support;

use std::path::{Path, PathBuf};

use rinse_core::apply::JournalKind;
use rinse_core::executor::{
    Clock, FixedClock, apply_uninstall, record_privileged, record_privileged_rollback,
    rollback_uninstall,
};
use rinse_core::{
    ApplyStatus, MatchConfidence, PrivilegedAction, PrivilegedOutcomeItem,
    PrivilegedRollbackOutcomeItem, RecordPrivilegedRequest, RecordPrivilegedRollbackRequest,
    RollbackStatus, UninstallApplyRequest, UninstallCategory, UninstallExecuteItem,
};
use support::fixture::{MemoryJournals, MemoryTrash, clock, make_file, temp_home};

fn item(path: &Path, category: UninstallCategory, requires_admin: bool) -> UninstallExecuteItem {
    UninstallExecuteItem {
        item_id: format!("id-{}", path.display()),
        path: path.to_path_buf(),
        category,
        bytes: 7,
        requires_admin,
        confidence: MatchConfidence::Exact,
    }
}

fn request(home: &Path, items: Vec<UninstallExecuteItem>) -> UninstallApplyRequest {
    UninstallApplyRequest {
        home: home.to_path_buf(),
        scope_label: "Demo".to_owned(),
        items,
        pkg_receipt_ids: Vec::new(),
    }
}

#[test]
fn hard_forbidden_paths_symlinks_and_roots_are_skipped_with_zero_moves() {
    let home = temp_home();
    let good = make_file(&home, "Library/Caches/com.example.ok");
    let link_target = make_file(&home, "Library/Caches/com.example.real");
    let link = home.join("Library/Caches/com.example.link");
    std::os::unix::fs::symlink(&link_target, &link).expect("建符号链接");
    let root = home.join("Library/Application Support");
    std::fs::create_dir_all(&root).expect("建根目录");
    let self_app = make_file(&home, "Rinse.app");
    let system = PathBuf::from("/System/Applications/Safari.app");
    let apple = PathBuf::from("/Library/Apple/System/Library/CoreServices/XProtect.app");

    let items = vec![
        item(&good, UninstallCategory::Caches, false),
        item(&link, UninstallCategory::Caches, false),
        item(&root, UninstallCategory::Caches, false),
        item(&self_app, UninstallCategory::AppBundle, false),
        item(&system, UninstallCategory::AppBundle, false),
        item(&apple, UninstallCategory::AppBundle, false),
    ];
    let trash = MemoryTrash::new(&home);
    let journals = MemoryJournals::new();
    let report = apply_uninstall(
        &request(&home, items),
        &trash,
        &journals,
        &clock(),
        Some(&self_app),
    )
    .expect("批次应能开始");

    assert_eq!(report.trashed_count, 1);
    assert_eq!(report.skipped_count, 5);
    assert_eq!(trash.moved_count(), 1);
    assert!(!good.exists());
    assert!(link.exists(), "symlink 不能被跟随移走");
    assert!(root.exists(), "白名单根目录本身不能被移走");
    assert!(self_app.exists(), "Rinse 自身必须受保护");
}

#[test]
fn journal_write_failure_aborts_before_any_move() {
    let home = temp_home();
    let file = make_file(&home, "Library/Caches/com.example.demo");
    let trash = MemoryTrash::new(&home);
    let journals = MemoryJournals::failing_at(1);

    let result = apply_uninstall(
        &request(&home, vec![item(&file, UninstallCategory::Caches, false)]),
        &trash,
        &journals,
        &clock(),
        None,
    );
    assert!(result.is_err());
    assert_eq!(trash.moved_count(), 0);
    assert!(file.exists());
}

#[test]
fn normal_and_privileged_items_split_into_two_phases() {
    let home = temp_home();
    let cache = make_file(&home, "Library/Caches/com.example.demo");
    let agent = make_file(&home, "Library/LaunchAgents/com.example.demo.plist");
    let prefs = make_file(&home, "Library/Preferences/com.example.demo.plist");
    let daemon = make_file(&home, "Library/LaunchAgents/com.example.daemon.plist");
    let receipt = make_file(&home, "Library/Application Support/com.example.pkg.plist");

    let mut request = request(
        &home,
        vec![
            item(&cache, UninstallCategory::Caches, false),
            item(&agent, UninstallCategory::LaunchAgent, false),
            item(&prefs, UninstallCategory::Preferences, false),
            item(&daemon, UninstallCategory::SystemLaunchDaemon, true),
            item(&receipt, UninstallCategory::PkgReceipts, true),
        ],
    );
    request.pkg_receipt_ids = vec!["com.example.pkg".to_owned()];
    let trash = MemoryTrash::new(&home);
    let journals = MemoryJournals::new();
    let report =
        apply_uninstall(&request, &trash, &journals, &clock(), None).expect("批次应能开始");

    assert_eq!(report.trashed_count, 3);
    // PkgReceipts 只产出单一 ForgetPkgReceipt，不再重复产出冲突的 TrashSystemPath。
    assert_eq!(report.pending_privileged.len(), 2);
    assert!(
        report
            .pending_privileged
            .iter()
            .any(|action| matches!(action, PrivilegedAction::BootoutAndTrashSystemPlist { .. }))
    );
    assert!(report.pending_privileged.iter().any(|action| matches!(
        action,
        PrivilegedAction::ForgetPkgReceipt { item_id, pkg_id, .. }
            if pkg_id == "com.example.pkg"
                && *item_id == item(&receipt, UninstallCategory::PkgReceipts, true).item_id
    )));
    assert!(report.user_launch_agent_plists.contains(&agent));
    assert!(
        report
            .preference_domains
            .contains(&"com.example.demo".to_owned())
    );
    assert!(!cache.exists());
    assert!(daemon.exists(), "系统域项必须等提权，不能提前动");
    assert!(receipt.exists());

    let record = journals.batch(&report.batch_id).expect("journal");
    assert_eq!(record.kind, JournalKind::Uninstall);
    assert!(record.items[3].requires_admin);

    let merged = record_privileged(
        &RecordPrivilegedRequest {
            home: home.clone(),
            batch_id: report.batch_id.clone(),
            outcomes: vec![
                PrivilegedOutcomeItem {
                    item_id: item(&daemon, UninstallCategory::SystemLaunchDaemon, true).item_id,
                    path: daemon.clone(),
                    status: ApplyStatus::Trashed,
                    trashed_path: Some(home.join(".Trash/daemon.plist")),
                    reason: None,
                },
                PrivilegedOutcomeItem {
                    item_id: item(&receipt, UninstallCategory::PkgReceipts, true).item_id,
                    path: receipt.clone(),
                    status: ApplyStatus::Trashed,
                    trashed_path: Some(home.join(".Trash/receipt.plist")),
                    reason: None,
                },
            ],
        },
        &journals,
        &clock(),
    )
    .expect("提权结果应能合并");
    assert_eq!(merged.trashed_count, 5);
    assert!(merged.pending_privileged.is_empty());
}

#[test]
fn rollback_is_reverse_order_skips_rebuilt_paths_and_keeps_privileged_pending() {
    let home = temp_home();
    let first = make_file(&home, "Library/Caches/com.example.first");
    let second = make_file(&home, "Library/Caches/com.example.second");
    let privileged = make_file(&home, "Library/LaunchAgents/com.example.daemon.plist");
    let mut request = request(
        &home,
        vec![
            item(&first, UninstallCategory::Caches, false),
            item(&second, UninstallCategory::Caches, false),
            item(&privileged, UninstallCategory::SystemLaunchDaemon, true),
        ],
    );
    request.scope_label = "Demo".to_owned();
    let trash = MemoryTrash::new(&home);
    let journals = MemoryJournals::new();
    let applied = apply_uninstall(&request, &trash, &journals, &clock(), None).expect("应用");
    // 模拟用户重建 second，并把提权项标记为已移入废纸篓。
    std::fs::create_dir_all(second.parent().expect("父目录")).expect("重建目录");
    std::fs::write(&second, b"rebuilt").expect("重建文件");
    std::fs::remove_file(&privileged).expect("模拟提权已移走");
    record_privileged(
        &RecordPrivilegedRequest {
            home: home.clone(),
            batch_id: applied.batch_id.clone(),
            outcomes: vec![PrivilegedOutcomeItem {
                item_id: item(&privileged, UninstallCategory::SystemLaunchDaemon, true).item_id,
                path: privileged.clone(),
                status: ApplyStatus::Trashed,
                trashed_path: Some(home.join(".Trash/daemon.plist")),
                reason: None,
            }],
        },
        &journals,
        &clock(),
    )
    .expect("合并提权");

    let rolled = rollback_uninstall(&home, &applied.batch_id, &trash, &journals, &clock(), None)
        .expect("回滚应能执行");

    assert_eq!(rolled.restored_count, 1, "first 应被放回，second 已重建");
    assert_eq!(rolled.skipped_count, 1);
    assert_eq!(rolled.pending_privileged_restore.len(), 1);
    assert!(rolled.notes.iter().any(|note| note.contains("bootout")));
    assert!(first.exists());
    assert_eq!(std::fs::read(&second).expect("second"), b"rebuilt");
    assert_eq!(trash.restore_count(), 1, "系统域项不能由普通 mover 放回");

    // 重复回滚必须跳过已经 Restored 的条目，绝不覆盖历史记录或重复移动。
    let again = rollback_uninstall(&home, &applied.batch_id, &trash, &journals, &clock(), None)
        .expect("重复回滚应安全");
    assert_eq!(again.restored_count, 0);
    assert_eq!(trash.restore_count(), 1);

    // 合并 Swift 回报的系统域提权放回结果后，pending 清空且计数准确。
    let merged_rb = record_privileged_rollback(
        &RecordPrivilegedRollbackRequest {
            home: home.clone(),
            batch_id: applied.batch_id.clone(),
            outcomes: vec![PrivilegedRollbackOutcomeItem {
                item_id: item(&privileged, UninstallCategory::SystemLaunchDaemon, true).item_id,
                path: privileged.clone(),
                trashed_path: home.join(".Trash/daemon.plist"),
                status: RollbackStatus::Restored,
                reason: None,
            }],
        },
        &journals,
        &clock(),
    )
    .expect("合并提权放回结果应成功");
    assert_eq!(merged_rb.restored_count, 2);
    assert!(merged_rb.pending_privileged_restore.is_empty());
}

#[test]
fn nested_and_duplicate_paths_are_refused() {
    let home = temp_home();
    let child = make_file(&home, "Library/Caches/com.example.parent/child");
    let parent = child.parent().expect("父目录").to_path_buf();
    let trash = MemoryTrash::new(&home);
    let journals = MemoryJournals::new();
    let report = apply_uninstall(
        &request(
            &home,
            vec![
                item(&child, UninstallCategory::Caches, false),
                item(&parent, UninstallCategory::Caches, false),
                item(&child, UninstallCategory::Caches, false),
            ],
        ),
        &trash,
        &journals,
        &clock(),
        None,
    )
    .expect("批次");
    assert_eq!(report.trashed_count, 1);
    assert_eq!(report.skipped_count, 2);
    assert_eq!(trash.moved_count(), 1);
}

#[test]
fn fixed_clock_reports_are_deterministic() {
    let home = temp_home();
    let file = make_file(&home, "Library/Caches/com.example.demo");
    let report = apply_uninstall(
        &request(&home, vec![item(&file, UninstallCategory::Caches, false)]),
        &MemoryTrash::new(&home),
        &MemoryJournals::new(),
        &FixedClock(1_796_290_805),
        None,
    )
    .expect("批次");
    assert_eq!(report.completed_at_unix, 1_796_290_805);
    assert_eq!(fixed_clock_marker(), 1_796_290_805);
}

fn fixed_clock_marker() -> u64 {
    FixedClock(1_796_290_805).now_unix()
}
