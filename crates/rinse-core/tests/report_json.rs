//! JSON 契约测试：字段集一旦变化，FFI 与 Swift 侧会一起坏掉。

use std::path::PathBuf;

use rinse_core::{
    Action, DiskStat, DispatchTrace, EntryKind, FdaState, Finding, MIB, MemoryReport, MemoryStat,
    Panel, Plan, PlanConfig, PressureLevel, Risk, ScanStats, StatusReport, WalkerKind, build,
};

const HOME: &str = "/Users/alice";

fn plan() -> Plan {
    let findings = vec![Finding {
        id: "user-caches-00000000000000aa".to_owned(),
        target: "user-caches".into(),
        path: PathBuf::from("/Users/alice/Library/Caches/Chromium"),
        kind: EntryKind::Cache,
        bytes: 8 * MIB,
        risk: Risk::Safe,
        age_days: Some(4),
        note: "12 个文件".to_owned(),
    }];
    let stats = ScanStats {
        targets_scanned: 1,
        files: 12,
        dirs: 1,
        bytes: 8 * MIB,
        elapsed_ms: 9,
        walker: WalkerKind::Fake,
        partial: false,
        unreadable_dirs: 0,
        warnings: Vec::new(),
    };
    let dispatch = DispatchTrace {
        chosen_by: "user".to_owned(),
        panel: Panel::Quick,
        min_bytes: MIB,
        min_age_days: 0,
        reasons: vec!["用户指定快洗".to_owned()],
    };
    build(
        &PathBuf::from(HOME),
        findings,
        &PlanConfig::for_panel(Panel::Quick),
        dispatch,
        stats,
    )
}

#[test]
fn plan_json_field_set_is_stable() {
    let value = serde_json::to_value(plan()).expect("Plan 必须可序列化");
    let mut keys: Vec<&str> = value
        .as_object()
        .expect("Plan 必须是对象")
        .keys()
        .map(String::as_str)
        .collect();
    keys.sort_unstable();
    assert_eq!(
        keys,
        vec![
            "dispatch",
            "findings",
            "generated_at_unix",
            "panel",
            "reclaimable_bytes",
            "scan",
            "schema_version",
            "selected",
            "skipped",
        ],
        "Plan 顶层字段是对外契约，变更需升 schema_version"
    );
    assert_eq!(value["schema_version"], 1);
    assert_eq!(value["panel"], "quick");
}

#[test]
fn plan_roundtrips_through_json() {
    let original = plan();
    let text = serde_json::to_string(&original).expect("序列化失败");
    let restored: Plan = serde_json::from_str(&text).expect("反序列化失败");
    assert_eq!(restored.reclaimable_bytes, original.reclaimable_bytes);
    assert_eq!(restored.selected.len(), original.selected.len());
    assert_eq!(restored.skipped.len(), original.skipped.len());
    assert_eq!(restored.findings[0].path, original.findings[0].path);
    assert_eq!(restored.scan.walker, WalkerKind::Fake);
}

#[test]
fn enum_serialization_uses_snake_case() {
    assert_eq!(serde_json::to_string(&Panel::Quick).unwrap(), "\"quick\"");
    assert_eq!(
        serde_json::to_string(&Panel::Delicate).unwrap(),
        "\"delicate\""
    );
    assert_eq!(
        serde_json::to_string(&EntryKind::SavedState).unwrap(),
        "\"saved_state\""
    );
    assert_eq!(serde_json::to_string(&Risk::High).unwrap(), "\"high\"");
    assert_eq!(
        serde_json::to_string(&FdaState::Unknown).unwrap(),
        "\"unknown\""
    );
    assert_eq!(
        serde_json::to_string(&Action::MoveToTrash).unwrap(),
        "\"move_to_trash\""
    );
    assert_eq!(
        serde_json::to_string(&PressureLevel::Critical).unwrap(),
        "\"critical\""
    );
    // target id 是裸字符串，不带包装。
    assert_eq!(
        serde_json::to_string(&rinse_core::TargetId::new("user-caches")).unwrap(),
        "\"user-caches\""
    );
}

#[test]
fn memory_pressure_derived_from_free_and_swap() {
    let normal = MemoryStat::new(34_359_738_368, 37.0, 9_663_676_416, 1_073_741_824);
    assert_eq!(normal.pressure, PressureLevel::Normal);

    let warning = MemoryStat::new(34_359_738_368, 18.0, 9_663_676_416, 1_073_741_824);
    assert_eq!(warning.pressure, PressureLevel::Warning);

    let critical = MemoryStat::new(34_359_738_368, 8.0, 9_663_676_416, 9_000_000_000);
    assert_eq!(critical.pressure, PressureLevel::Critical);

    // 零值不能 panic。
    let empty = MemoryStat::new(0, 0.0, 0, 0);
    assert_eq!(empty.swap_used_percent(), 0.0);
}

#[test]
fn status_report_shape() {
    let report = StatusReport::new(
        PathBuf::from(HOME),
        DiskStat {
            total_bytes: 994_662_584_320,
            free_bytes: 610_907_095_040,
            volume: "/".to_owned(),
        },
        MemoryStat::new(34_359_738_368, 37.0, 9_663_676_416, 1_073_741_824),
        FdaState::Denied,
    );
    let value = serde_json::to_value(&report).expect("StatusReport 必须可序列化");
    let object = value.as_object().expect("必须是对象");
    for key in [
        "schema_version",
        "generated_at_unix",
        "home",
        "disk",
        "memory",
        "full_disk_access",
    ] {
        assert!(object.contains_key(key), "缺少字段 {key}");
    }
    assert_eq!(value["full_disk_access"], "denied");
    assert_eq!(value["disk"]["volume"], "/");
    assert!(report.disk.free_percent() > 50.0);
}

#[test]
fn memory_report_carries_honest_notes() {
    let report = MemoryReport::new(MemoryStat::new(34_359_738_368, 37.0, 0, 0));
    assert_eq!(report.schema_version, 1);
    assert_eq!(report.notes.len(), 3);
    assert!(
        report.notes.iter().any(|n| n.contains("没有公开")),
        "必须诚实说明无法真正释放系统内存"
    );
    let value = serde_json::to_value(&report).expect("MemoryReport 必须可序列化");
    assert_eq!(value["schema_version"], 1);
}
