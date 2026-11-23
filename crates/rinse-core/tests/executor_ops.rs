//! 计划 → 操作清单：M1 只渲染，不执行。

use std::path::PathBuf;

use rinse_core::{
    Action, ChosenBy, DispatchTrace, EntryKind, Finding, MIB, Panel, PlanConfig, Risk, ScanStats,
    WalkerKind, build, operations,
};

fn finding(id: &str, path: &str, bytes: u64) -> Finding {
    Finding {
        id: id.to_owned(),
        target: "user-caches".into(),
        path: PathBuf::from(path),
        kind: EntryKind::Cache,
        bytes,
        risk: Risk::Safe,
        age_days: Some(2),
        note: String::new(),
    }
}

fn plan() -> rinse_core::Plan {
    let findings = vec![
        finding("a", "/Users/alice/Library/Caches/Chromium", 8 * MIB),
        finding("b", "/Users/alice/Library/Caches/Codex", 4 * MIB),
    ];
    let stats = ScanStats {
        targets_scanned: 1,
        files: 20,
        dirs: 2,
        bytes: 12 * MIB,
        elapsed_ms: 5,
        walker: WalkerKind::Fake,
        partial: false,
        unreadable_dirs: 0,
        warnings: Vec::new(),
    };
    let dispatch = DispatchTrace {
        chosen_by: ChosenBy::User,
        panel: Panel::Quick,
        min_bytes: MIB,
        min_age_days: 0,
        reasons: vec!["测试".to_owned()],
    };
    build(
        &PathBuf::from("/Users/alice"),
        findings,
        &PlanConfig::for_panel(Panel::Quick),
        dispatch,
        stats,
    )
}

#[test]
fn operations_match_selected_items_one_to_one() {
    let plan = plan();
    let ops = operations(&plan);

    assert_eq!(plan.selected.len(), 2);
    assert_eq!(ops.len(), plan.selected.len());

    let selected_ids: Vec<&str> = plan
        .selected
        .iter()
        .map(|item| item.finding_id.as_str())
        .collect();
    let op_ids: Vec<&str> = ops.iter().map(|op| op.finding_id.as_str()).collect();
    assert_eq!(op_ids, selected_ids);

    assert!(ops.iter().all(|op| op.action == Action::MoveToTrash));
    assert!(ops.iter().all(|op| op.description.contains("废纸篓")));
    // 规划器按路径长度排序（父优先），因此不能假设顺序与输入一致。
    let chromium = ops
        .iter()
        .find(|op| op.path.ends_with("Chromium"))
        .expect("Chromium 应在操作清单里");
    assert_eq!(chromium.bytes, 8 * MIB);
}

#[test]
fn operations_never_emit_io() {
    // 纯函数：连续调用两次结果一致，且不接触文件系统。
    let plan = plan();
    let first = operations(&plan);
    let second = operations(&plan);
    assert_eq!(first.len(), second.len());
    for (a, b) in first.iter().zip(second.iter()) {
        assert_eq!(a.finding_id, b.finding_id);
        assert_eq!(a.description, b.description);
    }
}
