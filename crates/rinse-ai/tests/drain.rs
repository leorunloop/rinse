//! 内存释放规则层的确定性测试：压力档位、候选筛选与安全护栏。

use rinse_ai::drain::{
    HIGH_CPU_ACTIVE_PERCENT, HeuristicDrainPolicy, MemoryDrainPolicy, POLICY_NAME,
};
use rinse_core::memory_drain::{
    DrainUserIntent, MemoryDiagnosisSnapshot, MemoryProcessGroup, ProcessGroupKind,
};
use rinse_core::{MemoryStat, PressureLevel};

const MB: u64 = 1024 * 1024;

/// 构造一份内存读数。
fn memory(pressure: PressureLevel, compressed_gb: u64) -> MemoryStat {
    MemoryStat {
        total_bytes: 32 * 1024 * MB,
        app_bytes: 8 * 1024 * MB,
        wired_bytes: 3 * 1024 * MB,
        compressed_bytes: compressed_gb * 1024 * MB,
        file_cache_bytes: 4 * 1024 * MB,
        swap_total_bytes: 0,
        swap_used_bytes: 0,
        pressure,
    }
}

/// 构造一个应用分组。
fn app(id: &str, name: &str, footprint_mb: u64) -> MemoryProcessGroup {
    MemoryProcessGroup {
        id: id.to_owned(),
        kind: ProcessGroupKind::AppBundle,
        name: name.to_owned(),
        bundle_id: Some(id.trim_start_matches("app:").to_owned()),
        bundle_path: Some(format!("/Applications/{name}.app")),
        primary_pid: 100,
        pids: vec![100],
        process_count: 1,
        footprint_bytes: footprint_mb * MB,
        footprint_exact: true,
        cpu_percent: 0.0,
        disk_io_active: false,
        protected: false,
        protected_reason: None,
        growth: None,
        children: Vec::new(),
    }
}

/// 构造一个受保护的系统分组。
fn protected(id: &str, name: &str, footprint_mb: u64) -> MemoryProcessGroup {
    MemoryProcessGroup {
        protected: true,
        protected_reason: Some("系统关键进程".to_owned()),
        kind: ProcessGroupKind::SystemProtected,
        ..app(id, name, footprint_mb)
    }
}

fn snapshot(memory: MemoryStat, groups: Vec<MemoryProcessGroup>) -> MemoryDiagnosisSnapshot {
    MemoryDiagnosisSnapshot { memory, groups }
}

#[test]
fn normal_pressure_keeps_the_tone_honest() {
    let groups = vec![
        app("app:com.example.a", "A", 900),
        app("app:com.example.b", "B", 400),
    ];
    let advice =
        HeuristicDrainPolicy.advise(&snapshot(memory(PressureLevel::Normal, 2), groups), None);

    assert_eq!(advice.policy, POLICY_NAME);
    assert!(advice.headline.contains("内存压力正常"));
    assert!(advice.headline.contains("并非必须"), "正常压力不应催促用户");
    assert_eq!(
        advice.recommended_group_ids,
        vec![
            "app:com.example.a".to_owned(),
            "app:com.example.b".to_owned()
        ]
    );
    assert!(advice.notes.iter().any(|note| note.contains("文件缓存")));
    assert!(advice.notes.iter().any(|note| note.contains("Swap")));
}

#[test]
fn warning_and_critical_pressure_escalate_the_wording() {
    let groups = vec![app("app:com.example.a", "A", 900)];
    let warning = HeuristicDrainPolicy.advise(
        &snapshot(memory(PressureLevel::Warning, 6), groups.clone()),
        None,
    );
    assert!(warning.headline.contains("内存压力偏高"));

    let critical =
        HeuristicDrainPolicy.advise(&snapshot(memory(PressureLevel::Critical, 12), groups), None);
    assert!(critical.headline.contains("内存压力危急"));
    assert!(critical.headline.contains("活动监视器"));
}

#[test]
fn unknown_pressure_is_reported_as_unknown() {
    let groups = vec![app("app:com.example.a", "A", 900)];
    let advice =
        HeuristicDrainPolicy.advise(&snapshot(memory(PressureLevel::Unknown, 3), groups), None);
    assert!(advice.headline.contains("未读到内核内存压力等级"));
}

#[test]
fn protected_and_io_active_groups_never_enter_the_recommendation() {
    let mut busy = app("app:com.example.busy", "Busy", 1200);
    busy.disk_io_active = true;
    let groups = vec![
        protected("sys:WindowServer", "WindowServer", 1600),
        busy,
        app("app:com.example.a", "A", 900),
    ];
    let advice =
        HeuristicDrainPolicy.advise(&snapshot(memory(PressureLevel::Warning, 5), groups), None);
    assert_eq!(
        advice.recommended_group_ids,
        vec!["app:com.example.a".to_owned()],
        "受保护与高 I/O 活跃的组都不能被推荐"
    );
}

#[test]
fn small_groups_are_filtered_as_noise() {
    let groups = vec![app("app:com.example.tiny", "Tiny", 40)];
    let advice =
        HeuristicDrainPolicy.advise(&snapshot(memory(PressureLevel::Warning, 5), groups), None);
    assert!(advice.recommended_group_ids.is_empty());
    assert!(advice.headline.contains("没有可安全释放的后台应用"));
}

#[test]
fn no_candidates_still_produces_a_readable_headline() {
    let advice = HeuristicDrainPolicy.advise(
        &snapshot(memory(PressureLevel::Normal, 0), Vec::new()),
        None,
    );
    assert!(advice.headline.contains("没有可安全释放的后台应用"));
    assert!(advice.recommended_group_ids.is_empty());
    assert_eq!(advice.notes.len(), 3);
}

#[test]
fn keep_bundle_ids_are_respected() {
    let groups = vec![
        app("app:com.example.a", "A", 900),
        app("app:com.example.b", "B", 400),
    ];
    let intent = DrainUserIntent {
        target_free_bytes: Some(1024 * MB),
        keep_bundle_ids: vec!["com.example.a".to_owned()],
        note: Some("准备剪视频".to_owned()),
    };
    let advice = HeuristicDrainPolicy.advise(
        &snapshot(memory(PressureLevel::Normal, 2), groups),
        Some(&intent),
    );
    assert_eq!(
        advice.recommended_group_ids,
        vec!["app:com.example.b".to_owned()],
        "用户要求保留的应用不得出现在推荐里"
    );
}

#[test]
fn recommendation_is_capped_and_sorted_by_footprint() {
    let groups: Vec<MemoryProcessGroup> = (0..9)
        .map(|index| {
            app(
                &format!("app:com.example.{index}"),
                &format!("App{index}"),
                300 + index * 100,
            )
        })
        .collect();
    let advice =
        HeuristicDrainPolicy.advise(&snapshot(memory(PressureLevel::Normal, 2), groups), None);
    assert_eq!(advice.recommended_group_ids.len(), 6, "最多推荐 6 个");
    assert_eq!(advice.recommended_group_ids[0], "app:com.example.8");
}

#[test]
fn standalone_processes_are_never_recommended() {
    let mut gopls = app("proc:gopls", "gopls", 800);
    gopls.kind = ProcessGroupKind::StandaloneProcess;
    gopls.bundle_id = None;
    gopls.bundle_path = None;
    let groups = vec![gopls, app("app:com.example.a", "A", 900)];
    let advice =
        HeuristicDrainPolicy.advise(&snapshot(memory(PressureLevel::Warning, 4), groups), None);
    assert_eq!(
        advice.recommended_group_ids,
        vec!["app:com.example.a".to_owned()],
        "独立 CLI / LSP 不能被当作后台应用推荐"
    );
}

#[test]
fn high_cpu_apps_are_never_recommended() {
    let mut busy = app("app:com.example.busy", "Busy", 1500);
    busy.cpu_percent = 12.5;
    assert!(busy.cpu_percent >= HIGH_CPU_ACTIVE_PERCENT);
    let groups = vec![busy, app("app:com.example.idle", "Idle", 700)];
    let advice =
        HeuristicDrainPolicy.advise(&snapshot(memory(PressureLevel::Warning, 4), groups), None);
    assert_eq!(
        advice.recommended_group_ids,
        vec!["app:com.example.idle".to_owned()],
        "高 CPU 活跃应用不得进入推荐"
    );
}
