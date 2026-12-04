//! 结构化跳过码：每条安全校验都要给出正确的 `skip_code`，且新增字段不破坏旧 JSON。
//!
//! 这些断言替代了界面过去的「解析中文文案」：只要跳过码对，文案怎么改都不会影响归类。

#[path = "executor_support/mod.rs"]
mod support;

use std::path::{Path, PathBuf};

use rinse_core::executor::apply;
use rinse_core::{ApplyOutcome, ApplyReport, ApplySkipCode, ApplyStatus, Risk};

use support::fixture::*;

/// 按原路径找结果。
fn outcome<'a>(report: &'a ApplyReport, path: &Path) -> &'a ApplyOutcome {
    report
        .outcomes
        .iter()
        .find(|outcome| outcome.path == path)
        .unwrap_or_else(|| panic!("结果里没有 {}", path.display()))
}

/// 本地就能判定的四类跳过：缺失、符号链接、越界、风险拒绝。
#[cfg(unix)]
#[test]
fn local_checks_carry_structured_codes() {
    let home = temp_home();
    let missing = home.join("gone.txt");
    let real = make_file(&home, "real.txt");
    let symlink = home.join("link.txt");
    std::os::unix::fs::symlink(&real, &symlink).expect("建符号链接");
    let outside = PathBuf::from("/tmp/rinse-skip-code-outside.txt");
    let high = make_file(&home, "high.txt");

    let report = apply(
        &request(
            &home,
            vec![
                item(&missing, Risk::Safe),
                item(&symlink, Risk::Safe),
                item(&outside, Risk::Safe),
                item(&high, Risk::High),
            ],
            false,
        ),
        &MemoryTrash::new(&home),
        &MemoryJournals::new(),
        &FakeProbe::idle(),
        &clock(),
    )
    .expect("批次应能开始");

    assert_eq!(report.skipped_count, 4);
    assert_eq!(
        outcome(&report, &missing).skip_code,
        Some(ApplySkipCode::Missing)
    );
    assert_eq!(
        outcome(&report, &symlink).skip_code,
        Some(ApplySkipCode::Symlink)
    );
    assert_eq!(
        outcome(&report, &outside).skip_code,
        Some(ApplySkipCode::OutOfScope)
    );
    assert_eq!(
        outcome(&report, &high).skip_code,
        Some(ApplySkipCode::RiskDenied)
    );
    for path in [&missing, &symlink, &outside, &high] {
        assert!(
            outcome(&report, path).blocking_processes.is_empty(),
            "非占用类跳过不该带进程名单"
        );
    }
}

/// 被占用：跳过码是 `in_use`，进程名单要排序去重后原样给出。
#[test]
fn in_use_code_carries_sorted_unique_processes() {
    let home = temp_home();
    let busy = make_file(&home, "busy/blob.bin");
    let busy_dir = busy.parent().expect("目录").to_path_buf();

    let report = apply(
        &request(&home, vec![item(&busy_dir, Risk::Safe)], false),
        &MemoryTrash::new(&home),
        &MemoryJournals::new(),
        &FakeProbe::with_users(&busy_dir, &["node", "Chrome", "Chrome"]),
        &clock(),
    )
    .expect("批次应能开始");

    let skipped = outcome(&report, &busy_dir);
    assert_eq!(skipped.status, ApplyStatus::Skipped);
    assert_eq!(skipped.skip_code, Some(ApplySkipCode::InUse));
    assert_eq!(
        skipped.blocking_processes,
        vec!["Chrome".to_owned(), "node".to_owned()],
        "进程名应去重并按字典序排列"
    );
    assert!(skipped.reason.as_deref().unwrap_or("").contains("Chrome"));
}

/// 批次内重复：第二条的跳过码是 `duplicate_or_nested`，不是泛化的「其他」。
///
/// 这里让第一条的移动失败：文件仍在原处，第二条才会走到「批次内去重」这一关。
/// 若第一条成功，第二条会先被存在性校验拦成 `missing`——那是既有且正确的顺序。
#[test]
fn duplicate_items_carry_the_duplicate_code() {
    let home = temp_home();
    let file = make_file(&home, "dup.txt");
    let trash = MemoryTrash::failing(&home, std::slice::from_ref(&file));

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

    assert_eq!(report.outcomes[0].status, ApplyStatus::Failed);
    assert_eq!(
        report.outcomes[1].skip_code,
        Some(ApplySkipCode::DuplicateOrNested)
    );
}

/// 占用探测失败与系统移动失败必须分开：前者是「查不清」，后者没有跳过码。
#[test]
fn probe_failure_and_move_failure_are_distinguishable() {
    let home = temp_home();
    let unknown = make_file(&home, "unknown.txt");
    let refused = make_file(&home, "refused.txt");

    let probe_failed = apply(
        &request(&home, vec![item(&unknown, Risk::Safe)], false),
        &MemoryTrash::new(&home),
        &MemoryJournals::new(),
        &FakeProbe::failing(),
        &clock(),
    )
    .expect("批次应能开始");
    let unknown_outcome = outcome(&probe_failed, &unknown);
    assert_eq!(unknown_outcome.skip_code, Some(ApplySkipCode::ProbeFailed));
    assert!(unknown_outcome.blocking_processes.is_empty());

    let trash = MemoryTrash::failing(&home, std::slice::from_ref(&refused));
    let move_failed = apply(
        &request(&home, vec![item(&refused, Risk::Safe)], false),
        &trash,
        &MemoryJournals::new(),
        &FakeProbe::idle(),
        &clock(),
    )
    .expect("批次应能开始");
    let refused_outcome = outcome(&move_failed, &refused);
    assert_eq!(refused_outcome.status, ApplyStatus::Failed);
    assert_eq!(refused_outcome.skip_code, None, "系统失败不是安全跳过");
}

/// 新增字段必须向后兼容：旧 JSON 缺字段能解码，空值序列化时省略。
#[test]
fn structured_fields_are_backward_compatible() {
    let old_json = r#"{
        "finding_id": "id-x",
        "path": "/Users/alice/x",
        "status": "skipped",
        "bytes": 7,
        "trashed_path": null,
        "reason": "目标已不存在或无法读取"
    }"#;
    let decoded: ApplyOutcome = serde_json::from_str(old_json).expect("旧 JSON 应能解码");
    assert_eq!(decoded.skip_code, None);
    assert!(decoded.blocking_processes.is_empty());

    let encoded = serde_json::to_value(&decoded).expect("应能序列化");
    assert!(
        encoded.get("skip_code").is_none(),
        "空值必须省略，保持与旧客户端一致的载荷形状"
    );
    assert!(encoded.get("blocking_processes").is_none());

    let with_code = ApplyOutcome {
        skip_code: Some(ApplySkipCode::InUse),
        blocking_processes: vec!["Chrome".to_owned(), "node".to_owned()],
        ..decoded
    };
    let encoded = serde_json::to_value(&with_code).expect("应能序列化");
    assert_eq!(
        encoded.get("skip_code").and_then(|value| value.as_str()),
        Some("in_use")
    );
    assert_eq!(
        encoded.get("blocking_processes"),
        Some(&serde_json::json!(["Chrome", "node"]))
    );
}
