//! 内存释放的纯逻辑测试：聚合、保护隔离与趋势判定。
//!
//! 全部离线构造，不读真实进程，因此可以在任何机器上复现。

use rinse_core::memory_drain::{
    MemoryTrendTracker, ProcessGroupKind, RawProcessSample, TREND_CAPACITY,
    aggregate_process_groups, attach_growth, filter_drain_targets, system_protected_reason,
};

const MB: u64 = 1024 * 1024;

/// 造一个进程样本。
fn sample(pid: i32, name: &str, footprint_mb: u64) -> RawProcessSample {
    RawProcessSample {
        pid,
        ppid: 1,
        uid: 501,
        name: name.to_owned(),
        executable_path: Some(format!("/Applications/Demo.app/Contents/MacOS/{name}")),
        bundle_id: None,
        bundle_path: None,
        bundle_name: None,
        footprint_bytes: footprint_mb * MB,
        footprint_exact: true,
        cpu_percent: Some(0.0),
        disk_io_active: false,
    }
}

/// 造一个 `.app` 内的进程样本。
fn app_sample(pid: i32, name: &str, footprint_mb: u64, bundle: &str) -> RawProcessSample {
    let mut entry = sample(pid, name, footprint_mb);
    entry.bundle_id = Some(bundle.to_owned());
    entry.bundle_path = Some(format!("/Applications/{bundle}.app"));
    entry.bundle_name = Some(bundle.to_owned());
    entry
}

#[test]
fn app_bundle_merges_processes_and_marks_big_helpers() {
    let samples = vec![
        app_sample(4120, "Demo", 600, "com.example.demo"),
        app_sample(4128, "Demo Helper (Renderer)", 900, "com.example.demo"),
        app_sample(4135, "Demo Helper", 300, "com.example.demo"),
        app_sample(4140, "Demo Helper (GPU)", 40, "com.example.demo"),
    ];
    let groups = aggregate_process_groups(&samples, 9999, None);

    assert_eq!(groups.len(), 1);
    let group = &groups[0];
    assert_eq!(group.kind, ProcessGroupKind::AppBundle);
    assert_eq!(group.id, "app:com.example.demo");
    assert_eq!(group.bundle_id.as_deref(), Some("com.example.demo"));
    assert_eq!(group.footprint_bytes, 1840 * MB);
    assert_eq!(group.process_count, 4);
    assert_eq!(group.pids, vec![4120, 4128, 4135, 4140]);
    // 主程序仍是 primary_pid；足迹更大的 Helper 必须留在 children 首位并标记可重置。
    assert_eq!(group.primary_pid, 4120, "主程序不能被膨胀 Helper 顶掉");
    assert_eq!(group.children.len(), 3);
    assert_eq!(group.children[0].name, "Demo Helper (Renderer)");
    assert!(
        group.children[0].resettable_subprocess,
        "≥256 MB 的 Helper 应可重置"
    );
    assert_eq!(group.children[1].name, "Demo Helper");
    assert!(group.children[1].resettable_subprocess);
    assert!(
        !group.children[2].resettable_subprocess,
        "小于 256 MB 的子进程不标记可重置"
    );
    assert!(group.footprint_exact);
}

#[test]
fn groups_sort_by_footprint_then_name() {
    let samples = vec![
        sample(10, "zeta", 100),
        sample(11, "alpha", 300),
        sample(12, "beta", 300),
    ];
    let groups = aggregate_process_groups(&samples, 9999, None);
    let names: Vec<&str> = groups.iter().map(|group| group.name.as_str()).collect();
    assert_eq!(names, vec!["alpha", "beta", "zeta"]);
}

#[test]
fn protected_processes_are_isolated_and_filtered_out() {
    assert!(
        system_protected_reason(501, "Rinse", None, 77, 77, None, None).is_some(),
        "Rinse 自身必须受保护"
    );
    assert!(
        system_protected_reason(
            501,
            "Rinse",
            None,
            88,
            77,
            Some("io.rinse.app"),
            Some("io.rinse.app")
        )
        .is_some(),
        "同 bundle 的推广进程也必须受保护"
    );
    assert!(system_protected_reason(0, "WindowServer", None, 178, 77, None, None).is_some());
    assert!(system_protected_reason(0, "launchd", None, 1, 77, None, None).is_some());
    assert!(system_protected_reason(0, "mdworker_shared", None, 300, 77, None, None).is_some());
    assert!(
        system_protected_reason(
            0,
            "helper",
            Some(std::path::Path::new("/usr/libexec/helper")),
            400,
            77,
            None,
            None
        )
        .is_some(),
        "root 且位于系统目录的进程必须受保护"
    );
    assert!(
        system_protected_reason(501, "node", None, 500, 77, None, None).is_none(),
        "普通用户进程不应被误判"
    );

    let samples = vec![
        app_sample(4120, "Demo", 600, "com.example.demo"),
        sample(178, "WindowServer", 1400),
        sample(77, "Rinse", 40),
    ];
    let groups = aggregate_process_groups(&samples, 77, Some("io.rinse.app"));

    let protected: Vec<&str> = groups
        .iter()
        .filter(|group| group.protected)
        .map(|group| group.name.as_str())
        .collect();
    assert!(protected.contains(&"WindowServer"));
    assert!(protected.contains(&"Rinse"));
    for group in groups.iter().filter(|group| group.protected) {
        assert_eq!(group.kind, ProcessGroupKind::SystemProtected);
        assert!(group.protected_reason.is_some());
    }

    let all_ids: Vec<String> = groups.iter().map(|group| group.id.clone()).collect();
    let kept = filter_drain_targets(&groups, &all_ids);
    assert_eq!(kept, vec!["app:com.example.demo".to_owned()]);

    let bogus = vec!["app:com.example.missing".to_owned()];
    assert!(filter_drain_targets(&groups, &bogus).is_empty());
}

#[test]
fn disk_io_active_is_preserved_per_group() {
    let mut busy = app_sample(4120, "Demo", 600, "com.example.demo");
    busy.disk_io_active = true;
    let mut idle = app_sample(4128, "Demo Helper", 100, "com.example.demo");
    idle.disk_io_active = false;
    let groups = aggregate_process_groups(&[busy, idle], 9999, None);
    assert_eq!(groups.len(), 1);
    assert!(groups[0].disk_io_active, "任一进程活跃即整组标记活跃");
}

#[test]
fn fallback_footprint_marks_group_inexact() {
    let mut fallback = app_sample(4128, "Demo Helper", 100, "com.example.demo");
    fallback.footprint_exact = false;
    let samples = vec![app_sample(4120, "Demo", 600, "com.example.demo"), fallback];
    let groups = aggregate_process_groups(&samples, 9999, None);
    assert!(!groups[0].footprint_exact);
}

#[test]
fn tracker_needs_ten_minutes_before_suspecting_a_leak() {
    let mut tracker = MemoryTrendTracker::new();
    let start = 1_000_000;
    // 9 分钟持续上涨：净增 900 MB，但跨度不足 10 分钟。
    for step in 0..=54_u64 {
        let groups = aggregate_process_groups(
            &[app_sample(
                4120,
                "Demo",
                600 + step * 16,
                "com.example.demo",
            )],
            9999,
            None,
        );
        tracker.record(start + step * 10, &groups);
    }
    let growth = tracker
        .growth_for("app:com.example.demo")
        .expect("有 2 帧以上就应给出增长信号");
    assert!(!growth.is_leaking_suspected, "不足 10 分钟不得判为泄漏");
    assert_eq!(growth.window_minutes, 9);
}

#[test]
fn tracker_ignores_small_or_short_growth() {
    let mut tracker = MemoryTrendTracker::new();
    let start = 1_000_000;
    // 30 分钟只涨 200 MB（< 300 MB 阈值）。
    for step in 0..=180_u64 {
        let groups = aggregate_process_groups(
            &[app_sample(4120, "Demo", 2000 + step, "com.example.demo")],
            9999,
            None,
        );
        tracker.record(start + step * 10, &groups);
    }
    let growth = tracker
        .growth_for("app:com.example.demo")
        .expect("跨度足够就要给出信号");
    assert!(
        !growth.is_leaking_suspected,
        "增长量未达 300 MB 不得判为泄漏"
    );
    assert!(growth.delta_bytes < 300 * MB.cast_signed());
}

#[test]
fn tracker_ignores_growth_that_falls_back() {
    let mut tracker = MemoryTrendTracker::new();
    let start = 1_000_000;
    // 先涨到 900 MB，再回落到 500 MB。
    let curve: Vec<u64> = (0..=90_u64)
        .map(|step| {
            if step <= 45 {
                400 + step * 10
            } else {
                850_u64.saturating_sub((step - 45) * 8).max(500)
            }
        })
        .collect();
    for (step, mb) in curve.iter().enumerate() {
        let groups = aggregate_process_groups(
            &[app_sample(4120, "Demo", *mb, "com.example.demo")],
            9999,
            None,
        );
        tracker.record(start + step as u64 * 10, &groups);
    }
    let growth = tracker
        .growth_for("app:com.example.demo")
        .expect("跨度足够就要给出信号");
    assert!(!growth.is_leaking_suspected, "先涨后落不得判为泄漏");
}

#[test]
fn tracker_flags_a_monotonic_rise() {
    let mut tracker = MemoryTrendTracker::new();
    let start = 1_000_000;
    // 30 帧/分钟：180 帧覆盖 1790 秒，从 500 MB 单调涨到 1395 MB。
    for step in 0..=179_u64 {
        let groups = aggregate_process_groups(
            &[app_sample(4120, "Demo", 500 + step * 5, "com.example.demo")],
            9999,
            None,
        );
        tracker.record(start + step * 10, &groups);
    }
    let growth = tracker
        .growth_for("app:com.example.demo")
        .expect("持续上涨必须给出信号");
    assert!(growth.is_leaking_suspected, "持续单调上涨应判为疑似泄漏");
    assert_eq!(growth.window_minutes, 29);
    assert_eq!(growth.delta_bytes, 895 * MB.cast_signed());

    let mut groups = aggregate_process_groups(
        &[app_sample(4120, "Demo", 1500, "com.example.demo")],
        9999,
        None,
    );
    attach_growth(&mut groups, Some(&tracker));
    assert!(
        groups[0]
            .growth
            .as_ref()
            .is_some_and(|g| g.is_leaking_suspected)
    );
}

#[test]
fn tracker_throttles_and_caps_frames() {
    let mut tracker = MemoryTrendTracker::new();
    for step in 0..=(TREND_CAPACITY as u64 * 2) {
        let groups = aggregate_process_groups(&[sample(10, "demo", 100)], 9999, None);
        tracker.record(step * 10, &groups);
        // 同一秒重复记录必须被忽略。
        tracker.record(step * 10, &groups);
    }
    assert_eq!(
        tracker.frame_count(),
        rinse_core::memory_drain::TREND_CAPACITY
    );
    assert!(!tracker.should_record(0), "时间倒退不得再次记录");
}

#[test]
fn group_cpu_percent_is_clamped() {
    let mut first = app_sample(4120, "Demo", 600, "com.example.demo");
    first.cpu_percent = Some(80.0);
    let mut second = app_sample(4128, "Demo Helper", 100, "com.example.demo");
    second.cpu_percent = Some(70.0);
    let groups = aggregate_process_groups(&[first, second], 9999, None);
    assert_eq!(groups[0].cpu_percent, 100.0, "组内合计不得越过 100%");
}
