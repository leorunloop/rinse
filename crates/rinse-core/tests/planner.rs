//! 档位矩阵、阈值、嵌套去重与越界防御。

use std::path::{Path, PathBuf};

use rinse_core::{
    DispatchTrace, EntryKind, Finding, MIB, Panel, Plan, PlanConfig, Risk, ScanStats, WalkerKind,
    build,
};

const HOME: &str = "/Users/alice";

fn home() -> PathBuf {
    PathBuf::from(HOME)
}

fn finding(
    target: &str,
    path: &str,
    bytes: u64,
    risk: Risk,
    kind: EntryKind,
    age_days: Option<u64>,
) -> Finding {
    Finding {
        id: format!("{target}-{}", path.rsplit('/').next().unwrap_or("root")),
        target: target.into(),
        path: PathBuf::from(path),
        kind,
        bytes,
        risk,
        age_days,
        note: String::new(),
    }
}

fn trace(panel: Panel) -> DispatchTrace {
    DispatchTrace {
        chosen_by: "user".to_owned(),
        panel,
        min_bytes: MIB,
        min_age_days: 0,
        reasons: vec!["测试".to_owned()],
    }
}

fn stats() -> ScanStats {
    ScanStats {
        targets_scanned: 1,
        files: 10,
        dirs: 2,
        bytes: 100 * MIB,
        elapsed_ms: 7,
        walker: WalkerKind::Fake,
        partial: false,
        unreadable_dirs: 0,
        warnings: Vec::new(),
    }
}

fn plan_for(panel: Panel, findings: Vec<Finding>) -> Plan {
    let cfg = PlanConfig::for_panel(panel);
    build(&home(), findings, &cfg, trace(panel), stats())
}

fn selected_paths(plan: &Plan) -> Vec<String> {
    let mut paths: Vec<String> = plan
        .selected
        .iter()
        .filter_map(|item| {
            plan.findings
                .iter()
                .find(|f| f.id == item.finding_id)
                .map(|f| f.path.display().to_string())
        })
        .collect();
    paths.sort();
    paths
}

#[test]
fn quick_selects_only_cache_and_log() {
    let findings = vec![
        finding(
            "user-caches",
            "/Users/alice/Library/Caches",
            10 * MIB,
            Risk::Safe,
            EntryKind::Cache,
            Some(3),
        ),
        finding(
            "user-logs",
            "/Users/alice/Library/Logs",
            10 * MIB,
            Risk::Safe,
            EntryKind::Log,
            Some(3),
        ),
        finding(
            "xcode-derived",
            "/Users/alice/Library/Developer/Xcode/DerivedData",
            10 * MIB,
            Risk::Safe,
            EntryKind::DerivedData,
            Some(3),
        ),
    ];
    let plan = plan_for(Panel::Quick, findings);
    assert_eq!(
        selected_paths(&plan),
        vec![
            "/Users/alice/Library/Caches".to_owned(),
            "/Users/alice/Library/Logs".to_owned()
        ]
    );
    assert!(
        plan.skipped
            .iter()
            .any(|s| s.reason.contains("类型") || s.reason.contains("范围")),
        "DerivedData 应因类型被跳过"
    );
}

#[test]
fn standard_rejects_caution_risk() {
    let findings = vec![
        finding(
            "saved-state",
            "/Users/alice/Library/Saved Application State",
            20 * MIB,
            Risk::Caution,
            EntryKind::SavedState,
            Some(3),
        ),
        finding(
            "user-caches",
            "/Users/alice/Library/Caches",
            20 * MIB,
            Risk::Safe,
            EntryKind::Cache,
            Some(3),
        ),
    ];
    let plan = plan_for(Panel::Standard, findings);
    assert_eq!(
        selected_paths(&plan),
        vec!["/Users/alice/Library/Caches".to_owned()]
    );
    assert!(
        plan.skipped.iter().any(|s| s.reason.contains("风险")),
        "Caution 项应因风险被跳过"
    );
}

#[test]
fn heavy_allows_caution_but_requires_age() {
    let old = finding(
        "xcode-archives",
        "/Users/alice/Library/Developer/Xcode/Archives",
        40 * MIB,
        Risk::Caution,
        EntryKind::Archive,
        Some(40),
    );
    let fresh = finding(
        "ios-device-support",
        "/Users/alice/Library/Developer/Xcode/iOS DeviceSupport",
        40 * MIB,
        Risk::Caution,
        EntryKind::DeviceSupport,
        Some(5),
    );
    let plan = plan_for(Panel::Heavy, vec![old, fresh]);
    assert_eq!(
        selected_paths(&plan),
        vec!["/Users/alice/Library/Developer/Xcode/Archives".to_owned()]
    );
    assert!(
        plan.skipped.iter().any(|s| s.reason.contains("天未变动")),
        "未满 30 天的项应被跳过"
    );
}

#[test]
fn min_bytes_filters_noise() {
    let tiny = finding(
        "user-caches",
        "/Users/alice/Library/Caches/tiny",
        1024,
        Risk::Safe,
        EntryKind::Cache,
        Some(1),
    );
    let plan = plan_for(Panel::Quick, vec![tiny]);
    assert!(plan.selected.is_empty());
    assert!(plan.skipped.iter().any(|s| s.reason.contains("阈值")));
    assert_eq!(plan.reclaimable_bytes, 0);
}

#[test]
fn nested_findings_are_deduplicated_by_parent() {
    let parent = finding(
        "user-caches",
        "/Users/alice/Library/Caches",
        30 * MIB,
        Risk::Safe,
        EntryKind::Cache,
        Some(2),
    );
    let child = finding(
        "user-caches",
        "/Users/alice/Library/Caches/Chromium",
        10 * MIB,
        Risk::Safe,
        EntryKind::Cache,
        Some(2),
    );
    let plan = plan_for(Panel::Quick, vec![child, parent]);
    assert_eq!(
        selected_paths(&plan),
        vec!["/Users/alice/Library/Caches".to_owned()],
        "父项已经覆盖子项"
    );
    assert_eq!(plan.reclaimable_bytes, 30 * MIB, "不能重复计数");
    assert!(
        plan.skipped
            .iter()
            .any(|s| s.reason.contains("已包含在") && s.path.ends_with("Chromium"))
    );
}

#[test]
fn findings_outside_home_are_never_selected() {
    let escaped = finding(
        "user-caches",
        "/etc/passwd",
        50 * MIB,
        Risk::Safe,
        EntryKind::Cache,
        Some(1),
    );
    let plan = plan_for(Panel::Quick, vec![escaped]);
    assert!(plan.selected.is_empty(), "越界路径绝不能入选");
    assert_eq!(plan.reclaimable_bytes, 0);
    assert!(
        plan.skipped.iter().any(|s| s.reason.contains("越界")),
        "越界项应带明确原因"
    );
}

#[test]
fn heavy_config_allows_high_risk_and_standard_does_not() {
    assert_eq!(PlanConfig::for_panel(Panel::Heavy).max_risk(), Risk::High);
    assert_eq!(
        PlanConfig::for_panel(Panel::Standard).max_risk(),
        Risk::Safe
    );
    assert_eq!(PlanConfig::for_panel(Panel::Quick).max_risk(), Risk::Safe);
    assert_eq!(
        PlanConfig::for_panel(Panel::Heavy).min_age_days,
        30,
        "强力洗要求 30 天未变动"
    );
    assert!(Path::new(HOME).is_absolute());
}

/// 档位必须是单调的：快洗 ⊆ 标准洗 ⊆ 强力洗。
///
/// 这是产品语义的硬约束——「强力洗」如果清得比「快洗」还少，用户会认为功能坏了。
#[test]
fn panels_are_monotonic_supersets() {
    let findings = vec![
        finding(
            "user-caches",
            "/Users/alice/Library/Caches/recent",
            30 * MIB,
            Risk::Safe,
            EntryKind::Cache,
            Some(1), // 刚变动过，快洗照样清
        ),
        finding(
            "user-logs",
            "/Users/alice/Library/Logs",
            10 * MIB,
            Risk::Safe,
            EntryKind::Log,
            Some(2),
        ),
        finding(
            "xcode-derived",
            "/Users/alice/Library/Developer/Xcode/DerivedData",
            20 * MIB,
            Risk::Safe,
            EntryKind::DerivedData,
            Some(3),
        ),
        finding(
            "saved-state",
            "/Users/alice/Library/Saved Application State",
            15 * MIB,
            Risk::Caution,
            EntryKind::SavedState,
            Some(60), // 满 60 天，强力洗应当纳入
        ),
        finding(
            "xcode-archives",
            "/Users/alice/Library/Developer/Xcode/Archives",
            40 * MIB,
            Risk::Caution,
            EntryKind::Archive,
            Some(3), // 未满 30 天，强力洗仍应跳过
        ),
    ];

    let quick = plan_for(Panel::Quick, findings.clone());
    let standard = plan_for(Panel::Standard, findings.clone());
    let heavy = plan_for(Panel::Heavy, findings);

    let q = selected_paths(&quick);
    let s = selected_paths(&standard);
    let h = selected_paths(&heavy);

    assert!(
        q.iter().all(|path| s.contains(path)),
        "快洗所选必须全部包含在标准洗里，实际 quick={q:?} standard={s:?}"
    );
    assert!(
        s.iter().all(|path| h.contains(path)),
        "强力洗必须是标准洗的超集，实际 standard={s:?} heavy={h:?}"
    );
    assert!(
        h.contains(&"/Users/alice/Library/Saved Application State".to_owned()),
        "满 30 天的 Caution 项应被强力洗纳入"
    );
    assert!(
        !h.contains(&"/Users/alice/Library/Developer/Xcode/Archives".to_owned()),
        "未满 30 天的 Caution 项不该被强力洗纳入"
    );
    assert!(
        heavy.reclaimable_bytes >= standard.reclaimable_bytes,
        "强力洗可回收量不应少于标准洗：{} < {}",
        heavy.reclaimable_bytes,
        standard.reclaimable_bytes
    );
}
