//! 系统读数的口径测试：CPU tick 差分、内存三分解、磁盘双口径。
//!
//! 这里全部是纯函数，不需要 macOS——平台的职责只是把原始计数喂进来
//! （`host_statistics` / `host_statistics64` / `statfs` / CoreFoundation）。

use std::path::PathBuf;

use rinse_core::{CpuStat, CpuTicks, DiskStat, FdaState, MemoryStat, PressureLevel, StatusReport};

const GIB: u64 = 1024 * 1024 * 1024;

// ---------------------------------------------------------------------------
// CPU
// ---------------------------------------------------------------------------

/// 10 核 ≈ 1000 ticks/s：1 秒窗口里 user 780 / system 150 / idle 70 应得 78% / 15% / 7%。
#[test]
fn cpu_percentages_from_tick_delta() {
    let prev = CpuTicks {
        user: 1_000,
        system: 500,
        idle: 9_000,
        nice: 10,
    };
    let cur = CpuTicks {
        user: 1_780,
        system: 650,
        idle: 9_070,
        nice: 10,
    };
    let stat = CpuStat::between(prev, cur, 1_000, 10).expect("有 tick 增长");
    assert!((stat.user_percent - 78.0).abs() < 1e-9, "{stat:?}");
    assert!((stat.system_percent - 15.0).abs() < 1e-9, "{stat:?}");
    assert!((stat.idle_percent - 7.0).abs() < 1e-9, "{stat:?}");
    assert!((stat.nice_percent - 0.0).abs() < 1e-9, "{stat:?}");
    // 四态之和必须正好 100。
    assert!((stat.sum_percent() - 100.0).abs() < 1e-9);
    // 使用率 = 100 - 空闲。
    assert!((stat.usage_percent() - 93.0).abs() < 1e-9);
    assert_eq!(stat.window_ms, 1_000);
    assert_eq!(stat.cores, 10);
}

/// tick 是 `u32`，10 核满载约 1000 ticks/s → 约 49.7 天回绕。回绕不能算出负数或 400%。
#[test]
fn cpu_handles_u32_wrap() {
    let prev = CpuTicks {
        user: u32::MAX - 9,
        system: u32::MAX - 4,
        idle: u32::MAX - 19,
        nice: 0,
    };
    let cur = CpuTicks {
        user: 9,
        system: 4,
        idle: 19,
        nice: 0,
    };
    // 回绕后的差值：user 19 / system 9 / idle 39 → 合计 67。
    let stat = CpuStat::between(prev, cur, 1_000, 10).expect("回绕后仍有增长");
    assert!((stat.sum_percent() - 100.0).abs() < 1e-9);
    assert!(stat.user_percent > 0.0 && stat.user_percent < 100.0);
    assert!(stat.idle_percent > stat.user_percent);
    assert!((stat.usage_percent() + stat.idle_percent - 100.0).abs() < 1e-9);
}

/// 两次采样之间没有任何 tick 增长（窗口太短/刚唤醒）→ 不编造百分比。
#[test]
fn cpu_returns_none_when_ticks_did_not_move() {
    let ticks = CpuTicks {
        user: 7,
        system: 3,
        idle: 90,
        nice: 0,
    };
    assert!(CpuStat::between(ticks, ticks, 100, 10).is_none());

    let zero = CpuTicks::default();
    assert!(CpuStat::between(zero, zero, 1_000, 10).is_none());
}

// ---------------------------------------------------------------------------
// 内存
// ---------------------------------------------------------------------------

/// 已用 = App + 联动 + 被压缩；可用 = 总量 − 已用；文件缓存不计入已用。
#[test]
fn memory_used_is_app_plus_wired_plus_compressed() {
    let stat = MemoryStat {
        total_bytes: 32 * GIB,
        app_bytes: 20 * GIB,
        wired_bytes: 3 * GIB,
        compressed_bytes: 4 * GIB,
        // 文件缓存不计入已用。
        file_cache_bytes: 5 * GIB,
        swap_total_bytes: 10 * GIB,
        swap_used_bytes: 2 * GIB,
        pressure: PressureLevel::Normal,
    };

    assert_eq!(stat.used_bytes(), 27 * GIB);
    assert_eq!(stat.available_bytes(), 5 * GIB);
    assert!((stat.used_percent() - 84.375).abs() < 1e-9);
    assert!((stat.available_percent() - 15.625).abs() < 1e-9);
    assert!((stat.used_percent() + stat.available_percent() - 100.0).abs() < 1e-9);
    assert_eq!(stat.pressure, PressureLevel::Normal);
    assert!((stat.swap_used_percent() - 20.0).abs() < 1e-9);
}

/// 极端输入：组件之和超过总量时，可用为 0、百分比夹到 100，不 panic、不出负数。
#[test]
fn memory_clamps_when_components_exceed_total() {
    let stat = MemoryStat {
        total_bytes: 8 * GIB,
        app_bytes: 9 * GIB,
        wired_bytes: 2 * GIB,
        compressed_bytes: 3 * GIB,
        ..MemoryStat::default()
    };
    assert_eq!(stat.used_bytes(), 14 * GIB);
    assert_eq!(stat.available_bytes(), 0);
    assert!((stat.used_percent() - 100.0).abs() < 1e-9);
    assert!((stat.available_percent() - 0.0).abs() < 1e-9);

    // swap 总量为 0（刚开机）时不能除零。
    assert_eq!(stat.swap_used_percent(), 0.0);
}

// ---------------------------------------------------------------------------
// 磁盘
// ---------------------------------------------------------------------------

/// 一份已归一化的磁盘读数，三个参数依次是总量、真实可写、含可清除的可用量。
fn disk_stat(total_bytes: u64, available_bytes: u64, important_available_bytes: u64) -> DiskStat {
    DiskStat {
        total_bytes,
        available_bytes,
        important_available_bytes,
        volume: "/".to_owned(),
    }
    .normalized()
}

/// 两个可用量 + 可清除空间 + 已用百分比的自洽性（数字取自一台真机的读数）。
#[test]
fn disk_dual_capacity_is_self_consistent() {
    let disk = DiskStat {
        // APFS 容器总量。
        total_bytes: 994_610_155_520,
        // statfs f_bavail：现在就写得进去。
        available_bytes: 601_307_144_192,
        // important-usage：含可清除。
        important_available_bytes: 607_853_511_388,
        volume: "/".to_owned(),
    }
    .normalized();
    assert_eq!(disk.purgeable_bytes(), 6_546_367_196);
    assert_eq!(
        disk.used_bytes() + disk.important_available_bytes,
        disk.total_bytes
    );
    assert!((disk.used_percent() - 38.88).abs() < 0.01);
    assert!((disk.used_percent() + disk.available_percent() - 100.0).abs() < 1e-9);
}

/// 读不到 important-usage 时平台层会退回 `available`：此时可清除为 0，换算仍然自洽。
#[test]
fn disk_without_important_usage_degrades_to_available() {
    let disk = disk_stat(100, 40, 40);
    assert_eq!(disk.purgeable_bytes(), 0);
    assert_eq!(disk.used_bytes(), 60);
    assert!((disk.available_percent() - 40.0).abs() < 1e-9);
}

/// 异常输入：important < available 时取 available（不许出现负的可清除空间），
/// 超过 total 时夹到 total。
#[test]
fn disk_normalizes_weird_capacity_values() {
    let below_available = disk_stat(100, 40, 30);
    assert_eq!(below_available.important_available_bytes, 40);
    assert_eq!(below_available.purgeable_bytes(), 0);

    let over_total = disk_stat(100, 40, 400);
    assert_eq!(over_total.important_available_bytes, 100);
    assert_eq!(over_total.used_bytes(), 0);
    assert!((over_total.available_percent() - 100.0).abs() < 1e-9);

    let available_over_total = disk_stat(100, 400, 400);
    assert_eq!(available_over_total.available_bytes, 100);
    assert_eq!(available_over_total.important_available_bytes, 100);

    let zero = disk_stat(0, 0, 0);
    assert_eq!(zero.used_percent(), 0.0);
    assert_eq!(zero.available_percent(), 0.0);
}

// ---------------------------------------------------------------------------
// status 载荷
// ---------------------------------------------------------------------------

/// `--no-cpu` 时 `cpu` 必须是 `null`（而不是 0%），JSON 里也要能看出来。
#[test]
fn status_without_cpu_serializes_null() {
    let report = StatusReport::new(
        PathBuf::from("/Users/alice"),
        None,
        disk_stat(100, 40, 45),
        MemoryStat {
            total_bytes: 8 * GIB,
            app_bytes: 2 * GIB,
            wired_bytes: GIB,
            compressed_bytes: GIB,
            ..MemoryStat::default()
        },
        FdaState::Unknown,
    );
    let value = serde_json::to_value(&report).expect("可序列化");
    assert!(value["cpu"].is_null(), "未采样必须是 null：{value}");
    assert_eq!(value["memory"]["pressure"], "unknown");
    assert_eq!(value["schema_version"], 2);
}
