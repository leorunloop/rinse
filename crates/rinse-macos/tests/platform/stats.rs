//! 真机读数的自洽性。
//!
//! 这些测试读的是当前机器的实时状态，所以只断言恒成立的关系（范围、求和、诚实说明），
//! 不断言具体数值。采样器的窗口规则不在这里测——那是纯逻辑，见 `cpu/sampler.rs` 的单测。

use std::path::Path;
use std::time::Duration;

use rinse_macos::{
    PlatformError, cpu_snapshot, memory_report, per_core_usage, status_for, status_with_cpu,
};
use rinse_testkit::FixtureHome;

#[test]
fn instant_status_is_plausible_and_has_no_cpu() {
    let home = FixtureHome::empty();
    let status = status_for(home.path()).expect("status 采集不应失败");
    assert_eq!(status.home, home.path());
    // 瞬时读数不采样 CPU：必须是 None，而不是 0%。
    assert!(status.cpu.is_none(), "status_for 不应采 CPU");

    let disk = &status.disk;
    assert!(disk.total_bytes > 0, "磁盘总量应大于 0");
    assert!(disk.available_bytes <= disk.important_available_bytes);
    assert!(disk.important_available_bytes <= disk.total_bytes);
    assert!(
        (disk.used_percent() + disk.available_percent() - 100.0).abs() < 1e-9,
        "已用 + 可用 必须等于 100%"
    );
    assert!(!disk.volume.is_empty(), "卷名不应为空");

    let memory = &status.memory;
    assert!(memory.total_bytes > 0, "内存总量应大于 0");
    assert!(memory.app_bytes > 0, "App 内存应大于 0");
    assert!(memory.wired_bytes > 0, "联动内存应大于 0");
    assert!(
        memory.used_bytes() <= memory.total_bytes,
        "已用内存不应超过总量：{memory:?}"
    );
    assert_eq!(
        memory.available_bytes() + memory.used_bytes(),
        memory.total_bytes
    );
    assert!(memory.swap_used_bytes <= memory.swap_total_bytes);
}

#[test]
fn memory_report_states_that_nothing_is_released() {
    let report = memory_report().expect("drain 报告不应失败");
    assert!(report.memory.total_bytes > 0);
    assert!(
        report.notes.iter().any(|note| note.contains("不执行")),
        "notes 必须说明不执行任何释放动作：{:?}",
        report.notes
    );
}

/// 阻塞采样 1 秒：四态之和必须是 100%，窗口与核数合理。
#[test]
fn cpu_snapshot_is_coherent() {
    let usage = status_with_cpu(Path::new("/"), Duration::from_millis(1000))
        .expect("CPU 采样不应失败")
        .cpu
        .expect("status_with_cpu 必须带上 CPU");
    assert!(
        (usage.sum_percent() - 100.0).abs() < 1e-6,
        "四态之和必须是 100%：{usage:?}"
    );
    assert!((usage.usage_percent() + usage.idle_percent - 100.0).abs() < 1e-6);
    assert!(usage.window_ms >= 900, "窗口应至少 900 ms：{usage:?}");
    assert!(usage.cores > 0, "核数应大于 0：{usage:?}");
}

/// 采样窗口太短必须报错，而不是给出噪声很大的百分比。
#[test]
fn short_windows_are_rejected() {
    let window = Duration::from_millis(50);
    let snapshot_err = cpu_snapshot(window).expect_err("50 ms 窗口必须被拒绝");
    assert!(
        matches!(
            snapshot_err,
            PlatformError::CpuWindowTooShort {
                window_ms: 50,
                min_ms: 500
            }
        ),
        "实际：{snapshot_err:?}"
    );
    let per_core_err = per_core_usage(window).expect_err("50 ms 窗口必须被拒绝");
    assert!(
        matches!(per_core_err, PlatformError::CpuWindowTooShort { .. }),
        "实际：{per_core_err:?}"
    );
}

/// 按核读数：序号连续，每核四态之和是 100%（或该核在窗口内没有 tick，全为 0）。
#[test]
fn per_core_usage_covers_every_core() {
    let cores = per_core_usage(Duration::from_millis(600)).expect("按核采样不应失败");
    assert!(!cores.is_empty(), "至少要有一个核");
    for (expected_index, core) in (0_u32..).zip(&cores) {
        assert_eq!(core.index, expected_index, "index 必须是 0..n 连续");
        let sum = core.user_percent + core.system_percent + core.idle_percent + core.nice_percent;
        assert!(
            (sum - 100.0).abs() < 1e-6 || sum == 0.0,
            "core{} 四态之和应为 100%（或全 0），实际 {sum}",
            core.index
        );
        assert!((0.0..=100.0).contains(&core.busy_percent()));
    }
}

#[test]
fn system_network_power_and_processes_collect_cleanly() {
    let home = FixtureHome::empty();
    let status = status_for(home.path()).expect("status 采集不应失败");
    let sys = status.system.expect("应包含主机系统信息");
    assert!(sys.model.is_some(), "应读到 Mac 机型");
    assert!(sys.uptime_seconds.is_some(), "应读到开机运行时长");
    assert!(sys.load_one.is_some(), "应读到系统平均负载");
    assert!(status.network.is_some(), "应包含网络累计流量结构");
    assert!(status.disk_io.is_some(), "应包含磁盘 I/O 累计结构");
    assert!(status.power.is_some(), "应包含电源摘要");
    assert!(
        !status.top_memory_processes.is_empty(),
        "应至少读到一个可访问的常驻内存进程"
    );
}
