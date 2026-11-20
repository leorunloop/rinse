//! `HeuristicPolicy` 的规则测试：纯数字输入，不碰磁盘。

use rinse_ai::{DispatchPolicy, HEAVY_MIN_AGE_DAYS, HeuristicPolicy, MIN_BYTES};
use rinse_core::{DiskStat, MIB, MemoryStat, Panel};

/// 以 GiB 为单位造磁盘状态。
fn disk(total_gib: u64, free_gib: u64) -> DiskStat {
    DiskStat {
        total_bytes: total_gib * 1024 * MIB,
        free_bytes: free_gib * 1024 * MIB,
        volume: "/System/Volumes/Data".to_owned(),
    }
}

/// 造内存状态；swap 总量固定 8 GiB，按百分比折算已用量。
fn memory(free_percent: f64, swap_used_percent: f64) -> MemoryStat {
    let swap_total = 8 * 1024 * MIB;
    let swap_used = (swap_total as f64 * swap_used_percent / 100.0) as u64;
    MemoryStat::new(32 * 1024 * MIB, free_percent, swap_total, swap_used)
}

#[test]
fn idle_disk_chooses_quick() {
    let decision = HeuristicPolicy.decide(&disk(100, 70), &memory(60.0, 0.0));
    assert_eq!(decision.panel, Panel::Quick);
    assert_eq!(decision.min_bytes, MIN_BYTES);
    assert_eq!(decision.min_bytes, MIB);
    assert_eq!(decision.min_age_days, 0);
    // 理由必须是人话，并带上实测百分比。
    assert!(
        decision.reasons[0].contains("70.0%"),
        "{:?}",
        decision.reasons
    );
    assert!(
        decision.reasons[0].contains("快洗"),
        "{:?}",
        decision.reasons
    );
}

#[test]
fn tight_disk_chooses_heavy() {
    let decision = HeuristicPolicy.decide(&disk(100, 10), &memory(60.0, 0.0));
    assert_eq!(decision.panel, Panel::Heavy);
    assert_eq!(decision.min_age_days, HEAVY_MIN_AGE_DAYS);
    assert_eq!(decision.min_age_days, 30);
    assert!(
        decision.reasons[0].contains("10.0%"),
        "{:?}",
        decision.reasons
    );
}

#[test]
fn middling_disk_chooses_standard() {
    let decision = HeuristicPolicy.decide(&disk(100, 32), &memory(60.0, 0.0));
    assert_eq!(decision.panel, Panel::Standard);
    assert_eq!(decision.min_age_days, 0);
    assert!(
        decision.reasons[0].contains("32.0%"),
        "{:?}",
        decision.reasons
    );
}

#[test]
fn high_swap_appends_drain_advice() {
    // 磁盘中间值 → 标准洗；swap 使用率 80% > 50% → 追加排水建议。
    let decision = HeuristicPolicy.decide(&disk(100, 40), &memory(60.0, 80.0));
    assert_eq!(decision.panel, Panel::Standard);
    assert!(
        decision
            .reasons
            .iter()
            .any(|r| r.contains("排水建议：内存压力偏高")),
        "reasons = {:?}",
        decision.reasons
    );
}

#[test]
fn low_memory_appends_drain_advice() {
    // 内存空闲 10% < 15% → 同样追加排水建议。
    let decision = HeuristicPolicy.decide(&disk(100, 40), &memory(10.0, 0.0));
    assert_eq!(decision.panel, Panel::Standard);
    assert!(
        decision
            .reasons
            .iter()
            .any(|r| r.contains("排水建议：内存压力偏高")),
        "reasons = {:?}",
        decision.reasons
    );
}

#[test]
fn healthy_memory_adds_no_drain_advice() {
    let decision = HeuristicPolicy.decide(&disk(100, 40), &memory(50.0, 10.0));
    assert!(!decision.reasons.iter().any(|r| r.contains("排水建议")));
}

#[test]
fn thresholds_are_exclusive() {
    // 恰好 50% 不算「> 50%」，恰好 15% 不算「< 15%」，两者都落标准洗。
    assert_eq!(
        HeuristicPolicy
            .decide(&disk(100, 50), &memory(50.0, 0.0))
            .panel,
        Panel::Standard
    );
    assert_eq!(
        HeuristicPolicy
            .decide(&disk(100, 15), &memory(50.0, 0.0))
            .panel,
        Panel::Standard
    );
}

#[test]
fn unknown_capacity_is_conservative_and_honest() {
    let decision = HeuristicPolicy.decide(&disk(0, 0), &memory(50.0, 0.0));
    assert_eq!(decision.panel, Panel::Heavy);
    assert!(
        decision.reasons[0].contains("未知"),
        "reasons = {:?}",
        decision.reasons
    );
}

#[test]
fn policy_is_usable_via_trait_object() {
    // CLI / FFI 会以 `&dyn DispatchPolicy` 持有策略，这里守住对象安全。
    let policy: &dyn DispatchPolicy = &HeuristicPolicy;
    let decision = policy.decide(&disk(100, 70), &memory(50.0, 0.0));
    assert_eq!(decision.panel, Panel::Quick);
}
