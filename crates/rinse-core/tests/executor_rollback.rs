//! `rollback`：逆序放回、原路径已重建时安全跳过、批次 id 防穿越。

#![expect(
    clippy::expect_used,
    reason = "测试里前置条件不成立就没有继续的意义：直接 panic 并说明卡在哪一步"
)]

#[path = "executor_support/mod.rs"]
mod support;

use std::path::PathBuf;

use rinse_core::executor::{apply, rollback};
use rinse_core::{
    ApplyStatus, CleanAction, JournalItem, JournalRecord, Risk, RollbackRequest, RollbackStatus,
};

use rinse_core::JournalStore;

use support::fixture::*;

// ── 回滚 ──────────────────────────────────────────────────────────────────

fn apply_then_prepare_rollback() -> (PathBuf, MemoryTrash, MemoryJournals, String) {
    let home = temp_home();
    let a = make_file(&home, "one.txt");
    let b = make_file(&home, "two.txt");
    let trash = MemoryTrash::new(&home);
    let journals = MemoryJournals::new();
    let report = apply(
        &request(
            &home,
            vec![item(&a, Risk::Safe), item(&b, Risk::Safe)],
            false,
        ),
        &trash,
        &journals,
        &FakeProbe::idle(),
        &clock(),
    )
    .expect("应成功");
    (home, trash, journals, report.batch_id)
}

#[test]
fn rollback_restores_in_reverse_order() {
    let (home, trash, journals, batch_id) = apply_then_prepare_rollback();

    let report = rollback(
        &RollbackRequest {
            home: home.clone(),
            batch_id: batch_id.clone(),
        },
        &trash,
        &journals,
        &clock(),
    )
    .expect("应能回滚");

    assert_eq!(report.restored_count, 2);
    assert_eq!(report.batch_id, batch_id);
    // 逆序：最后移出的 two.txt 先放回。
    assert_eq!(report.outcomes[0].path, home.join("two.txt"));
    assert!(home.join("one.txt").exists());
    assert!(home.join("two.txt").exists());
}

#[test]
fn rollback_skips_when_original_path_was_recreated() {
    let (home, trash, journals, batch_id) = apply_then_prepare_rollback();

    // 应用重新生成了原路径——回滚绝不能覆盖它。
    let recreated = home.join("one.txt");
    std::fs::write(&recreated, b"new content from app").expect("重建文件");

    let report = rollback(
        &RollbackRequest {
            home: home.clone(),
            batch_id,
        },
        &trash,
        &journals,
        &clock(),
    )
    .expect("应能回滚");

    assert_eq!(report.restored_count, 1, "只有未被重建的那条放回");
    assert_eq!(report.skipped_count, 1);
    let skipped = report
        .outcomes
        .iter()
        .find(|o| o.status == RollbackStatus::Skipped)
        .expect("应有一条跳过");
    assert!(
        skipped
            .reason
            .as_deref()
            .unwrap_or("")
            .contains("已被重新创建")
    );
    assert_eq!(
        std::fs::read(&recreated).expect("读回"),
        b"new content from app",
        "应用写入的新内容必须完好"
    );
}

#[test]
fn rollback_rejects_path_traversal_batch_ids() {
    let home = temp_home();
    let trash = MemoryTrash::new(&home);
    let journals = MemoryJournals::new();

    for bad in ["../escape", "a/b", "a.b", "", "批次"] {
        let result = rollback(
            &RollbackRequest {
                home: home.clone(),
                batch_id: bad.to_owned(),
            },
            &trash,
            &journals,
            &clock(),
        );
        assert!(result.is_err(), "非法批次 id 必须被拒：{bad:?}");
    }
}

#[test]
fn rollback_of_unknown_batch_fails_cleanly() {
    let home = temp_home();
    let result = rollback(
        &RollbackRequest {
            home: home.clone(),
            batch_id: "batch-0000000000".to_owned(),
        },
        &MemoryTrash::new(&home),
        &MemoryJournals::new(),
        &clock(),
    );
    assert!(result.is_err());
}

#[test]
fn rollback_records_status_back_into_the_journal() {
    let (home, trash, journals, batch_id) = apply_then_prepare_rollback();
    rollback(
        &RollbackRequest {
            home: home.clone(),
            batch_id: batch_id.clone(),
        },
        &trash,
        &journals,
        &clock(),
    )
    .expect("应能回滚");

    let record = journals.batch(&batch_id).expect("批次应还在");
    assert!(
        record
            .items
            .iter()
            .all(|item| item.rollback_status.is_some())
    );
}

// ── Journal 被篡改时的护栏 ────────────────────────────────────────────────

/// Journal 是从磁盘读回来的，可能被外部改动。原路径越出 `$HOME`（或**等于** `$HOME`）
/// 时必须拒绝放回。
///
/// 这条比「误删」更严重：一个被篡改的 journal 能把任意路径写回 `$HOME` 之外。
#[test]
fn rollback_refuses_tampered_paths_outside_home() {
    let home = temp_home();
    // 三种典型篡改：系统文件、`$HOME` 之外的普通路径、`$HOME` 自身。
    let cases: [(&str, PathBuf); 3] = [
        ("etc-hosts", PathBuf::from("/etc/hosts")),
        ("tmp-evil", PathBuf::from("/tmp/evil")),
        ("home-itself", home.clone()),
    ];

    for (name, target) in cases {
        let journals = MemoryJournals::new();
        let batch_id = format!("batch-{name}");
        let record = JournalRecord {
            schema_version: 1,
            batch_id: batch_id.clone(),
            scope_label: "全部".to_owned(),
            allow_caution: false,
            started_at_unix: 0,
            updated_at_unix: 0,
            items: vec![JournalItem {
                finding_id: name.to_owned(),
                path: target.clone(),
                bytes: 1,
                risk: Risk::Safe,
                action: CleanAction::MoveToTrash,
                apply_status: Some(ApplyStatus::Trashed),
                trashed_path: Some(home.join(".Trash").join(name)),
                reason: None,
                skip_code: None,
                blocking_processes: Vec::new(),
                uninstall_category: None,
                requires_admin: false,
                rollback_status: None,
                rollback_reason: None,
            }],
            kind: rinse_core::apply::JournalKind::Clean,
            notes: Vec::new(),
        };
        journals.write_batch(&home, &record).expect("写入伪造批次");

        let trash = MemoryTrash::new(&home);
        let report = rollback(
            &RollbackRequest {
                home: home.clone(),
                batch_id,
            },
            &trash,
            &journals,
            &clock(),
        )
        .expect("回滚本身应能执行");

        assert_eq!(report.restored_count, 0, "{name}: 越界路径绝不能放回");
        assert_eq!(report.skipped_count, 1, "{name}: 应安全跳过");
        assert_eq!(report.outcomes[0].path, target, "{name}: 结果要指向原条目");
        let reason = report.outcomes[0].reason.as_deref().unwrap_or("");
        assert!(
            reason.contains("越出允许域"),
            "{name}: 应明确说明是作用域校验拦下的：{reason}"
        );
        assert_eq!(
            trash.restore_count(),
            0,
            "{name}: 不该调用 restore_from_trash"
        );
    }
}
