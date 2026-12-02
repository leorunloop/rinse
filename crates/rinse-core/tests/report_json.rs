//! JSON 契约测试：字段集一旦变化，FFI 与 Swift 侧会一起坏掉。

use std::path::PathBuf;

use rinse_core::{
    Action, ChosenBy, CpuStat, CpuTicks, DiskIoStat, DiskIoTotals, DiskStat, DispatchTrace,
    EntryKind, FdaState, Finding, MIB, MemoryReport, MemoryStat, NetworkStat, NetworkTotals, Panel,
    Plan, PlanConfig, PowerStat, PressureLevel, ProcessEntry, Risk, ScanStats, StatusReport,
    SystemInfo, WalkerKind, build,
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
        chosen_by: ChosenBy::User,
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
    assert_eq!(value["schema_version"], 2);
    assert_eq!(value["panel"], "quick");
    assert_eq!(value["dispatch"]["chosen_by"], "user");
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
fn pressure_levels_come_from_kernel_values() {
    assert_eq!(PressureLevel::from_kernel_level(1), PressureLevel::Normal);
    assert_eq!(PressureLevel::from_kernel_level(2), PressureLevel::Warning);
    assert_eq!(PressureLevel::from_kernel_level(4), PressureLevel::Critical);
    // 更高等级按危急处理，未知值一律 Unknown（不猜）。
    assert_eq!(PressureLevel::from_kernel_level(8), PressureLevel::Critical);
    assert_eq!(PressureLevel::from_kernel_level(0), PressureLevel::Unknown);
    assert_eq!(PressureLevel::from_kernel_level(-1), PressureLevel::Unknown);

    assert!(PressureLevel::Warning.is_pressured());
    assert!(PressureLevel::Critical.is_pressured());
    assert!(!PressureLevel::Normal.is_pressured());
    assert!(!PressureLevel::Unknown.is_pressured());

    // 零值不能 panic。
    let empty = MemoryStat::default();
    assert_eq!(empty.swap_used_percent(), 0.0);
    assert_eq!(empty.used_percent(), 0.0);
    assert_eq!(empty.available_bytes(), 0);
}

/// 顶层字段集是契约：新增/删除字段时这个测试必须失败（有意设置的摩擦）。
#[test]
fn status_report_shape() {
    let cpu = CpuStat::between(
        CpuTicks {
            user: 100,
            system: 50,
            idle: 850,
            nice: 0,
        },
        CpuTicks {
            user: 300,
            system: 150,
            idle: 1550,
            nice: 0,
        },
        1000,
        10,
    )
    .expect("tick 有增长就必须算得出百分比");

    let report = StatusReport::new(
        PathBuf::from(HOME),
        Some(cpu),
        DiskStat {
            total_bytes: 994_610_155_520,
            available_bytes: 601_307_144_192,
            important_available_bytes: 607_853_511_388,
            volume: "/".to_owned(),
        },
        MemoryStat {
            total_bytes: 34_359_738_368,
            app_bytes: 20_580_000_000,
            wired_bytes: 3_650_000_000,
            compressed_bytes: 3_780_000_000,
            file_cache_bytes: 5_320_000_000,
            swap_total_bytes: 5_120_000_000,
            swap_used_bytes: 3_640_000_000,
            pressure: PressureLevel::Normal,
        },
        FdaState::Denied,
    );
    let value = serde_json::to_value(&report).expect("StatusReport 必须可序列化");
    let object = value.as_object().expect("必须是对象");
    for key in [
        "schema_version",
        "generated_at_unix",
        "home",
        "cpu",
        "disk",
        "memory",
        "full_disk_access",
    ] {
        assert!(object.contains_key(key), "缺少字段 {key}");
    }
    assert_eq!(value["schema_version"], 2);
    assert_eq!(value["full_disk_access"], "denied");
    assert_eq!(value["disk"]["volume"], "/");

    // 嵌套字段同样是契约（Swift 侧按这些键解码）。
    for key in [
        "total_bytes",
        "available_bytes",
        "important_available_bytes",
        "volume",
    ] {
        assert!(value["disk"].get(key).is_some(), "disk 缺少字段 {key}");
    }
    for key in [
        "total_bytes",
        "app_bytes",
        "wired_bytes",
        "compressed_bytes",
        "file_cache_bytes",
        "swap_total_bytes",
        "swap_used_bytes",
        "pressure",
    ] {
        assert!(value["memory"].get(key).is_some(), "memory 缺少字段 {key}");
    }
    for key in [
        "user_percent",
        "system_percent",
        "idle_percent",
        "nice_percent",
        "window_ms",
        "cores",
    ] {
        assert!(value["cpu"].get(key).is_some(), "cpu 缺少字段 {key}");
    }

    assert_eq!(value["cpu"]["user_percent"], 20.0);
    assert_eq!(value["cpu"]["system_percent"], 10.0);
    assert_eq!(value["cpu"]["idle_percent"], 70.0);
    assert_eq!(value["memory"]["pressure"], "normal");
    assert_eq!(
        value["disk"]["important_available_bytes"],
        607_853_511_388_u64
    );
}

#[test]
fn memory_report_carries_honest_notes() {
    let report = MemoryReport::new(MemoryStat {
        total_bytes: 34_359_738_368,
        app_bytes: 20_580_000_000,
        wired_bytes: 3_650_000_000,
        compressed_bytes: 3_780_000_000,
        file_cache_bytes: 5_320_000_000,
        pressure: PressureLevel::Normal,
        ..MemoryStat::default()
    });
    assert_eq!(report.schema_version, 2);
    assert_eq!(report.notes.len(), 3);
    assert!(
        report.notes.iter().any(|n| n.contains("没有公开")),
        "必须诚实说明无法真正释放系统内存"
    );
    let value = serde_json::to_value(&report).expect("MemoryReport 必须可序列化");
    assert_eq!(value["schema_version"], 2);
}

#[test]
fn telemetry_deltas_compute_rates_and_reject_counter_resets() {
    let first = NetworkStat::between(
        None,
        NetworkTotals {
            rx_bytes: 1_000,
            tx_bytes: 500,
        },
        0,
    );
    assert_eq!(first.rx_bytes_per_sec, None);
    assert_eq!(first.tx_bytes_per_sec, None);
    assert_eq!(first.total_rx_bytes, 1_000);

    let delta = NetworkStat::between(
        Some(NetworkTotals {
            rx_bytes: 1_000,
            tx_bytes: 500,
        }),
        NetworkTotals {
            rx_bytes: 3_000,
            tx_bytes: 1_500,
        },
        500,
    );
    assert_eq!(delta.rx_bytes_per_sec, Some(4_000));
    assert_eq!(delta.tx_bytes_per_sec, Some(2_000));

    let reset = DiskIoStat::between(
        Some(DiskIoTotals {
            read_bytes: 5_000,
            write_bytes: 1_000,
        }),
        DiskIoTotals {
            read_bytes: 200,
            write_bytes: 2_000,
        },
        1_000,
    );
    assert_eq!(reset.read_bytes_per_sec, None);
    assert_eq!(reset.write_bytes_per_sec, Some(1_000));
}

#[test]
fn status_report_extended_telemetry_roundtrips() {
    let mut report = StatusReport::new(
        PathBuf::from(HOME),
        None,
        DiskStat {
            total_bytes: 1_000,
            available_bytes: 400,
            important_available_bytes: 450,
            volume: "/".to_owned(),
        },
        MemoryStat::default(),
        FdaState::Granted,
    );
    report.system = Some(SystemInfo {
        model: Some("Mac17,2".to_owned()),
        chip: Some("Apple M5".to_owned()),
        os_version: Some("27.2.1".to_owned()),
        uptime_seconds: Some(72_000),
        load_one: Some(2.4),
        load_five: Some(2.1),
        load_fifteen: Some(1.9),
    });
    report.cpu_cores_percent = vec![12.5, 48.0];
    report.power = Some(PowerStat {
        on_ac: true,
        battery_percent: Some(80),
        is_charging: Some(false),
        cycle_count: Some(42),
        health_percent: Some(98),
        time_remaining_minutes: None,
    });
    report.top_memory_processes = vec![ProcessEntry {
        pid: 100,
        name: "WindowServer".to_owned(),
        cpu_percent: Some(8.5),
        memory_bytes: 512 * MIB,
    }];

    let text = serde_json::to_string(&report).expect("必须可序列化");
    let decoded: StatusReport = serde_json::from_str(&text).expect("必须可反序列化");
    assert_eq!(decoded.system, report.system);
    assert_eq!(decoded.cpu_cores_percent, vec![12.5, 48.0]);
    assert_eq!(decoded.power, report.power);
    assert_eq!(decoded.top_memory_processes, report.top_memory_processes);
}
