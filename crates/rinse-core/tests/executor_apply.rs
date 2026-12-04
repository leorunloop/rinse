//! `apply` 的安全状态机：5 项二次校验、journal 先落盘、部分失败不中断整批。
//!
//! 全部用内存假实现 + 真实临时目录：废纸篓与 journal 都是可注入的，
//! 因此这里测的是**决策**，不测 macOS API 本身（那部分在 `rinse-macos` 的平台测试里）。

#[path = "executor_support/mod.rs"]
mod support;

use std::path::PathBuf;

use rinse_core::executor::apply;
use rinse_core::{ApplyStatus, Risk};

use support::fixture::*;

// ── 风险硬校验 ────────────────────────────────────────────────────────────

#[test]
fn high_risk_items_are_always_refused() {
    let home = temp_home();
    let file = make_file(&home, "danger.txt");
    let trash = MemoryTrash::new(&home);
    let journals = MemoryJournals::new();

    // 即使显式 allow_caution，High 也不放过。
    let report = apply(
        &request(&home, vec![item(&file, Risk::High)], true),
        &trash,
        &journals,
        &FakeProbe::idle(),
        &clock(),
    )
    .expect("批次本身应能开始");

    assert_eq!(report.trashed_count, 0);
    assert_eq!(report.skipped_count, 1);
    assert_eq!(report.outcomes[0].status, ApplyStatus::Skipped);
    assert!(file.exists(), "High 项绝不能被动过");
    assert_eq!(trash.moved_count(), 0);
}

#[test]
fn caution_items_require_explicit_authorization() {
    let home = temp_home();
    let file = make_file(&home, "playwright.bin");

    // 未授权：跳过。
    let trash = MemoryTrash::new(&home);
    let refused = apply(
        &request(&home, vec![item(&file, Risk::Caution)], false),
        &trash,
        &MemoryJournals::new(),
        &FakeProbe::idle(),
        &clock(),
    )
    .expect("批次应能开始");
    assert_eq!(refused.skipped_count, 1);
    assert!(file.exists());

    // 授权后：执行。
    let trash2 = MemoryTrash::new(&home);
    let allowed = apply(
        &request(&home, vec![item(&file, Risk::Caution)], true),
        &trash2,
        &MemoryJournals::new(),
        &FakeProbe::idle(),
        &clock(),
    )
    .expect("批次应能开始");
    assert_eq!(allowed.trashed_count, 1);
    assert!(!file.exists());
}

// ── 允许域与符号链接 ───────────────────────────────────────────────────────

#[test]
fn paths_outside_home_and_dotdot_escapes_are_refused() {
    let home = temp_home();
    let inside = make_file(&home, "ok.txt");
    let outside = PathBuf::from("/tmp/rinse-not-in-home.txt");

    let escaped = home.join("..").join("escaped.txt");
    let trash = MemoryTrash::new(&home);
    let report = apply(
        &request(
            &home,
            vec![
                item(&outside, Risk::Safe),
                item(&escaped, Risk::Safe),
                item(&inside, Risk::Safe),
            ],
            false,
        ),
        &trash,
        &MemoryJournals::new(),
        &FakeProbe::idle(),
        &clock(),
    )
    .expect("批次应能开始");

    assert_eq!(report.skipped_count, 2, "越界与 .. 逃逸都应被拦");
    assert_eq!(report.trashed_count, 1, "只有合法那条被执行");
    assert!(!inside.exists());
}

#[cfg(unix)]
#[test]
fn symlink_targets_are_refused_not_followed() {
    let home = temp_home();
    let real = make_file(&home, "real.txt");
    let link = home.join("link.txt");
    std::os::unix::fs::symlink(&real, &link).expect("建符号链接");

    let trash = MemoryTrash::new(&home);
    let report = apply(
        &request(&home, vec![item(&link, Risk::Safe)], false),
        &trash,
        &MemoryJournals::new(),
        &FakeProbe::idle(),
        &clock(),
    )
    .expect("批次应能开始");

    assert_eq!(report.skipped_count, 1);
    assert_eq!(trash.moved_count(), 0);
    assert!(real.exists(), "绝不能顺着链接删掉被指向的文件");
    assert!(link.exists());
}

// ── 批次内去重与父子嵌套 ──────────────────────────────────────────────────

#[test]
fn parent_and_child_in_one_batch_skip_the_child() {
    let home = temp_home();
    let parent = make_file(&home, "dir/child.txt");
    let parent_dir = parent.parent().expect("父目录").to_path_buf();

    let trash = MemoryTrash::new(&home);
    let report = apply(
        &request(
            &home,
            vec![item(&parent_dir, Risk::Safe), item(&parent, Risk::Safe)],
            false,
        ),
        &trash,
        &MemoryJournals::new(),
        &FakeProbe::idle(),
        &clock(),
    )
    .expect("批次应能开始");

    assert_eq!(report.trashed_count, 1, "父目录移出即可");
    assert_eq!(report.skipped_count, 1, "子路径应被这一步拦下");
    assert_eq!(trash.moved_count(), 1);
}

#[test]
fn duplicate_paths_are_only_moved_once() {
    let home = temp_home();
    let file = make_file(&home, "dup.txt");
    let trash = MemoryTrash::new(&home);

    let report = apply(
        &request(
            &home,
            vec![item(&file, Risk::Safe), item(&file, Risk::Safe)],
            false,
        ),
        &trash,
        &MemoryJournals::new(),
        &FakeProbe::idle(),
        &clock(),
    )
    .expect("批次应能开始");

    assert_eq!(report.trashed_count, 1);
    assert_eq!(report.skipped_count, 1);
    assert_eq!(trash.moved_count(), 1);
}

// ── Journal 先落盘 ────────────────────────────────────────────────────────

#[test]
fn journal_write_failure_aborts_before_touching_any_file() {
    let home = temp_home();
    let file = make_file(&home, "untouched.txt");
    let trash = MemoryTrash::new(&home);
    // 第 1 次写入即失败 = 批次头都没落盘。
    let journals = MemoryJournals::failing_at(1);

    let result = apply(
        &request(&home, vec![item(&file, Risk::Safe)], false),
        &trash,
        &journals,
        &FakeProbe::idle(),
        &clock(),
    );

    assert!(result.is_err(), "journal 落盘失败必须整体报错");
    assert_eq!(trash.moved_count(), 0, "零文件被改动");
    assert!(file.exists(), "文件必须原封不动");
}

#[test]
fn journal_is_written_before_the_first_move() {
    let home = temp_home();
    let file = make_file(&home, "ordered.txt");
    let trash = MemoryTrash::new(&home);
    let journals = MemoryJournals::new();

    apply(
        &request(&home, vec![item(&file, Risk::Safe)], false),
        &trash,
        &journals,
        &FakeProbe::idle(),
        &clock(),
    )
    .expect("应成功");

    // 第 1 次写入发生在任何移动之前：写入次数 ≥ 移动次数 + 1。
    assert!(journals.write_count() > trash.moved_count());
    assert!(journals.write_count() >= 2, "至少有批次头与收尾两次");
}

// ── 部分失败不中断整批 ────────────────────────────────────────────────────

#[test]
fn partial_failure_does_not_abort_the_batch() {
    let home = temp_home();
    let first = make_file(&home, "a.txt");
    let second = make_file(&home, "b.txt");
    let third = make_file(&home, "c.txt");

    let trash = MemoryTrash::failing(&home, std::slice::from_ref(&second));
    let report = apply(
        &request(
            &home,
            vec![
                item(&first, Risk::Safe),
                item(&second, Risk::Safe),
                item(&third, Risk::Safe),
            ],
            false,
        ),
        &trash,
        &MemoryJournals::new(),
        &FakeProbe::idle(),
        &clock(),
    )
    .expect("批次应能开始");

    assert_eq!(report.trashed_count, 2);
    assert_eq!(report.failed_count, 1);
    assert_eq!(report.skipped_count, 0);
    assert!(!third.exists(), "失败项之后的条目仍要执行");
    assert_eq!(report.trashed_bytes, 14);
}

#[test]
fn report_counts_match_outcomes() {
    let home = temp_home();
    let good = make_file(&home, "good.txt");
    let bad = make_file(&home, "bad.txt");
    let missing = home.join("never-existed.txt");

    let trash = MemoryTrash::failing(&home, std::slice::from_ref(&bad));
    let report = apply(
        &request(
            &home,
            vec![
                item(&good, Risk::Safe),
                item(&bad, Risk::Safe),
                item(&missing, Risk::Safe),
            ],
            false,
        ),
        &trash,
        &MemoryJournals::new(),
        &FakeProbe::idle(),
        &clock(),
    )
    .expect("批次应能开始");

    assert_eq!(
        report.trashed_count + report.skipped_count + report.failed_count,
        report.outcomes.len() as u64
    );
    assert!(
        report.batch_id.starts_with("batch-1796290805-"),
        "batch_id 应带时间戳前缀与序号：{}",
        report.batch_id
    );
    assert_eq!(report.completed_at_unix, 1_796_290_805);
}

// ── 占用检测（第 6 项校验）────────────────────────────────────────────────

/// 目标正被进程使用时跳过，并在原因里点名是哪个进程。
///
/// 这条护栏防的是最常见的现实情形：用户正在用浏览器，却在清理它的缓存目录。
#[test]
fn in_use_targets_are_skipped_with_the_process_named() {
    let home = temp_home();
    let busy = make_file(&home, "Google/Cache/blob.bin");
    let idle = make_file(&home, "Codex/blob.bin");
    let busy_dir = busy
        .parent()
        .and_then(|p| p.parent())
        .expect("目录")
        .to_path_buf();

    let trash = MemoryTrash::new(&home);
    let report = apply(
        &request(
            &home,
            vec![item(&busy_dir, Risk::Safe), item(&idle, Risk::Safe)],
            false,
        ),
        &trash,
        &MemoryJournals::new(),
        &FakeProbe::with_users(&busy_dir, &["Google Chrome"]),
        &clock(),
    )
    .expect("批次应能开始");

    assert_eq!(report.trashed_count, 1, "只有未被占用的那条被执行");
    assert_eq!(report.skipped_count, 1);

    let skipped = report
        .outcomes
        .iter()
        .find(|o| o.status == ApplyStatus::Skipped)
        .expect("应有一条跳过");
    let reason = skipped.reason.as_deref().unwrap_or("");
    assert!(reason.contains("Google Chrome"), "原因应点名进程：{reason}");
    assert!(busy_dir.exists(), "被占用的目录绝不能动");
}

/// 查不清占用情况时保守跳过，而不是冒险移走。
#[test]
fn probe_failure_skips_conservatively() {
    let home = temp_home();
    let file = make_file(&home, "unknown.txt");
    let trash = MemoryTrash::new(&home);

    let report = apply(
        &request(&home, vec![item(&file, Risk::Safe)], false),
        &trash,
        &MemoryJournals::new(),
        &FakeProbe::failing(),
        &clock(),
    )
    .expect("批次应能开始");

    assert_eq!(report.trashed_count, 0);
    assert_eq!(report.skipped_count, 1);
    assert!(file.exists(), "查不清时不应移动文件");
    let reason = report.outcomes[0].reason.as_deref().unwrap_or("");
    assert!(reason.contains("无法确认"), "应说明是保守跳过：{reason}");
}

/// 占用检测在廉价校验之后：越界路径不该触发进程枚举。
#[test]
fn out_of_scope_paths_do_not_reach_the_probe() {
    let home = temp_home();
    let outside = PathBuf::from("/tmp/rinse-not-in-home-probe.txt");
    let trash = MemoryTrash::new(&home);

    // 探针声称「什么都占用」，但越界项应在更早的检查就被拦下，
    // 因此结果里不该出现占用相关的跳过原因。
    let report = apply(
        &request(&home, vec![item(&outside, Risk::Safe)], false),
        &trash,
        &MemoryJournals::new(),
        &FakeProbe::with_users(&outside, &["某进程"]),
        &clock(),
    )
    .expect("批次应能开始");

    let reason = report.outcomes[0].reason.as_deref().unwrap_or("");
    assert!(reason.contains("越出允许域"), "应先被允许域拦下：{reason}");
}

// ── 批次 id 唯一性与快照复用 ──────────────────────────────────────────────

/// 同一秒内连续两次清理必须生成不同的 batch_id，否则后一批会覆盖前一批的 journal。
///
/// 覆盖的后果不是「日志不好看」：前一批的文件还在废纸篓里，却失去了回滚依据。
#[test]
fn same_second_batches_do_not_collide() {
    let home = temp_home();
    let a = make_file(&home, "a.txt");
    let b = make_file(&home, "b.txt");
    let journals = MemoryJournals::new();
    // 固定时钟：两次调用看到的 `now_unix` 完全一样。
    let fixed = clock();

    let first = apply(
        &request(&home, vec![item(&a, Risk::Safe)], false),
        &MemoryTrash::new(&home),
        &journals,
        &FakeProbe::idle(),
        &fixed,
    )
    .expect("第一批应能开始");

    let second = apply(
        &request(&home, vec![item(&b, Risk::Safe)], false),
        &MemoryTrash::new(&home),
        &journals,
        &FakeProbe::idle(),
        &fixed,
    )
    .expect("第二批应能开始");

    assert_ne!(
        first.batch_id, second.batch_id,
        "同一秒内的两批必须有不同的 batch_id"
    );
    // 两批的 journal 都要还在。
    assert!(
        journals.batch(&first.batch_id).is_some(),
        "第一批记录被覆盖了"
    );
    assert!(
        journals.batch(&second.batch_id).is_some(),
        "第二批记录不见了"
    );
    assert!(journals.write_count() >= 4, "两批各至少写两次");
}

/// 整批只拍一次占用快照，而不是每个条目各扫一遍全机进程。
#[test]
fn usage_snapshot_is_taken_once_per_batch() {
    let home = temp_home();
    // 五个都需要走到「占用检查」这一关的条目。
    let files: Vec<PathBuf> = (0..5)
        .map(|i| make_file(&home, &format!("item-{i}.txt")))
        .collect();
    let items: Vec<_> = files.iter().map(|f| item(f, Risk::Safe)).collect();

    let probe = CountingProbe::idle();
    let report = apply(
        &request(&home, items, false),
        &MemoryTrash::new(&home),
        &MemoryJournals::new(),
        &probe,
        &clock(),
    )
    .expect("批次应能开始");

    assert_eq!(report.trashed_count, 5);
    assert_eq!(probe.snapshot_count(), 1, "整批应只拍一次快照");
    assert_eq!(probe.per_item_count(), 5, "每个条目在快照上查一次");
}

/// 前 4 项廉价校验没过时，连一次全机扫描都不该发生。
///
/// 这是 2.2 的另一半：快照不仅要「整批只拍一次」，还要「只在值得拍的时候拍」。
#[test]
fn early_rejections_never_take_a_usage_snapshot() {
    let home = temp_home();
    let outside = PathBuf::from("/tmp/rinse-not-in-home-snapshot.txt");
    let probe = CountingProbe::idle();

    let report = apply(
        &request(&home, vec![item(&outside, Risk::Safe)], false),
        &MemoryTrash::new(&home),
        &MemoryJournals::new(),
        &probe,
        &clock(),
    )
    .expect("批次应能开始");

    assert_eq!(report.skipped_count, 1);
    assert_eq!(probe.snapshot_count(), 0, "越界项不该触发全机扫描");
    assert_eq!(probe.per_item_count(), 0, "也不该走逐条兜底查询");
}
