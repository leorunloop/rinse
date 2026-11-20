//! `HeuristicPolicy` 的规则测试：纯数字输入，不碰磁盘。

use rinse_ai::{DispatchPolicy, HEAVY_MIN_AGE_DAYS, HeuristicPolicy, MIN_BYTES};
use rinse_core::{DiskStat, MIB, MemoryStat, Panel, PressureLevel};

/// 以 GiB 为单位造磁盘状态；`available_gib` 是 important-usage 口径的可用量
/// （可清除空间为 0，两个可用量相同）。
fn disk(total_gib: u64, available_gib: u64) -> DiskStat {
    disk_with_purgeable(total_gib, available_gib, available_gib)
}

/// 两个「可用」量分开给：`writable_gib` 是 `f_bavail` 的真实可写空间，
/// `important_gib` 是含可清除空间的 important-usage 可用量。
fn disk_with_purgeable(total_gib: u64, writable_gib: u64, important_gib: u64) -> DiskStat {
    DiskStat::new(
        total_gib * 1024 * MIB,
        writable_gib * 1024 * MIB,
        important_gib * 1024 * MIB,
        "/".to_owned(),
    )
}

/// 造内存状态：总 32 GiB，已用 22 GiB（App 16 + 联动 4 + 被压缩 2），
/// 文件缓存 6 GiB 不计入已用；swap 固定 8 GiB 总量、已用 6 GiB（75%）。
///
/// swap 占比故意给高：旧规则会因此追加排水建议，新规则只看内核压力等级，
/// 这组数据正好用来守住「swap 百分比不再参与判定」。
fn memory(pressure: PressureLevel) -> MemoryStat {
    MemoryStat::new(
        32 * 1024 * MIB,
        16 * 1024 * MIB,
        4 * 1024 * MIB,
        2 * 1024 * MIB,
        6 * 1024 * MIB,
        8 * 1024 * MIB,
        6 * 1024 * MIB,
    )
    .with_pressure(pressure)
}

#[test]
fn idle_disk_chooses_quick() {
    let decision = HeuristicPolicy.decide(&disk(100, 70), &memory(PressureLevel::Normal));
    assert_eq!(decision.panel, Panel::Quick);
    assert_eq!(decision.min_bytes, MIN_BYTES);
    assert_eq!(decision.min_bytes, MIB);
    assert_eq!(decision.min_age_days, 0);
    // 理由必须是人话，带上实测百分比，并说清用的是哪个口径。
    assert!(
        decision.reasons[0].contains("磁盘可用率"),
        "{:?}",
        decision.reasons
    );
    assert!(
        decision.reasons[0].contains("important-usage"),
        "{:?}",
        decision.reasons
    );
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
    let decision = HeuristicPolicy.decide(&disk(100, 10), &memory(PressureLevel::Normal));
    assert_eq!(decision.panel, Panel::Heavy);
    assert_eq!(decision.min_age_days, HEAVY_MIN_AGE_DAYS);
    assert_eq!(decision.min_age_days, 30);
    assert!(
        decision.reasons[0].contains("10.0%"),
        "{:?}",
        decision.reasons
    );
    assert!(
        decision.reasons[0].contains("强力洗"),
        "{:?}",
        decision.reasons
    );
}

#[test]
fn middling_disk_chooses_standard() {
    let decision = HeuristicPolicy.decide(&disk(100, 32), &memory(PressureLevel::Normal));
    assert_eq!(decision.panel, Panel::Standard);
    assert_eq!(decision.min_age_days, 0);
    assert!(
        decision.reasons[0].contains("32.0%"),
        "{:?}",
        decision.reasons
    );
    assert!(
        decision.reasons[0].contains("标准洗"),
        "{:?}",
        decision.reasons
    );
}

#[test]
fn purgeable_space_counts_as_available() {
    // 真实可写只有 10%（< 15%），但含可清除空间的可用率是 70%（> 50%）：
    // 口径必须跟 Finder 一致，选快洗而不是强力洗。
    let decision = HeuristicPolicy.decide(
        &disk_with_purgeable(100, 10, 70),
        &memory(PressureLevel::Normal),
    );
    assert_eq!(decision.panel, Panel::Quick);
    assert!(
        decision.reasons[0].contains("70.0%"),
        "{:?}",
        decision.reasons
    );
}

#[test]
fn warning_pressure_appends_drain_advice() {
    // 磁盘中间值 → 标准洗；内核压力 warning → 追加排水建议。
    let decision = HeuristicPolicy.decide(&disk(100, 40), &memory(PressureLevel::Warning));
    assert_eq!(decision.panel, Panel::Standard);
    let hint = decision
        .reasons
        .iter()
        .find(|reason| reason.contains("排水建议"))
        .unwrap_or_else(|| panic!("reasons = {:?}", decision.reasons));
    assert!(hint.contains("内存压力偏高"), "hint = {hint}");
    // 理由里要带上内核等级与 swap 的字节现场，而不是百分比。
    assert!(hint.contains("内核压力等级"), "hint = {hint}");
    assert!(hint.contains("swap 已用 6.0 GiB"), "hint = {hint}");
    assert!(hint.contains("已分配 8.0 GiB"), "hint = {hint}");
    assert!(!hint.contains('%'), "排水建议里不应再出现百分比：{hint}");
}

#[test]
fn critical_pressure_uses_the_critical_label() {
    let decision = HeuristicPolicy.decide(&disk(100, 40), &memory(PressureLevel::Critical));
    let hint = decision
        .reasons
        .iter()
        .find(|reason| reason.contains("排水建议"))
        .unwrap_or_else(|| panic!("reasons = {:?}", decision.reasons));
    assert!(hint.contains("内存压力危急"), "hint = {hint}");
}

#[test]
fn high_swap_alone_no_longer_triggers_drain_advice() {
    // swap 已用 6 GiB / 8 GiB = 75%：旧规则会触发，新规则只认内核压力等级。
    for pressure in [PressureLevel::Normal, PressureLevel::Unknown] {
        let decision = HeuristicPolicy.decide(&disk(100, 40), &memory(pressure));
        assert!(
            !decision.reasons.iter().any(|r| r.contains("排水建议")),
            "pressure = {pressure:?}，reasons = {:?}",
            decision.reasons
        );
    }
}

#[test]
fn thresholds_are_exclusive() {
    // 恰好 50% 不算「> 50%」，恰好 15% 不算「< 15%」，两者都落标准洗。
    assert_eq!(
        HeuristicPolicy
            .decide(&disk(100, 50), &memory(PressureLevel::Normal))
            .panel,
        Panel::Standard
    );
    assert_eq!(
        HeuristicPolicy
            .decide(&disk(100, 15), &memory(PressureLevel::Normal))
            .panel,
        Panel::Standard
    );
}

#[test]
fn unknown_capacity_is_conservative_and_honest() {
    let decision = HeuristicPolicy.decide(&disk(0, 0), &memory(PressureLevel::Normal));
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
    let decision = policy.decide(&disk(100, 70), &memory(PressureLevel::Normal));
    assert_eq!(decision.panel, Panel::Quick);
}
