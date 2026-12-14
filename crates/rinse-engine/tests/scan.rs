//! 扫描用例的端到端测试：真实遍历一个 fixture home，核对计划的内容。

use std::fs;
use std::path::PathBuf;

use rinse_core::{ChosenBy, Panel, WalkerKind};
use rinse_engine::{EngineError, PanelChoice, ScanRequest, WalkerChoice, plan_scan};
use rinse_testkit::FixtureHome;

const MIB: u64 = 1024 * 1024;

fn request(home: &FixtureHome, panel: PanelChoice, walker: WalkerChoice) -> ScanRequest {
    ScanRequest {
        panel,
        walker,
        ..ScanRequest::new(home.path().to_path_buf())
    }
}

#[test]
fn quick_plan_selects_large_caches_and_logs_and_explains_the_rest() {
    let home = FixtureHome::with_typical_junk();
    let plan = plan_scan(&request(&home, PanelChoice::Quick, WalkerChoice::Fast))
        .expect("绝对路径的 home 不应失败");

    assert_eq!(plan.panel, Panel::Quick);
    assert_eq!(plan.dispatch.chosen_by, ChosenBy::User);
    assert_eq!(plan.scan.walker, WalkerKind::Fast);
    assert!(!plan.scan.partial);

    // 4 MiB 的缓存目录 + 2 MiB 的日志目录入选；100 KiB 的小目录低于阈值。
    assert_eq!(plan.reclaimable_bytes, 6 * MIB);
    assert_eq!(plan.selected.len(), 2);
    let skipped_small = plan
        .skipped
        .iter()
        .find(|note| note.path.ends_with("Library/Caches/small"))
        .expect("小目录应出现在 skipped 里");
    assert!(
        skipped_small.reason.contains("阈值"),
        "{}",
        skipped_small.reason
    );
    assert!(
        plan.findings
            .iter()
            .all(|finding| finding.path.starts_with(home.path())),
        "候选项不得越出扫描根"
    );
}

#[test]
fn both_walkers_produce_the_same_plan() {
    let home = FixtureHome::with_typical_junk();
    let fast = plan_scan(&request(&home, PanelChoice::Standard, WalkerChoice::Fast)).expect("fast");
    let portable = plan_scan(&request(
        &home,
        PanelChoice::Standard,
        WalkerChoice::Portable,
    ))
    .expect("portable");

    assert_eq!(portable.scan.walker, WalkerKind::Portable);
    assert_eq!(fast.reclaimable_bytes, portable.reclaimable_bytes);
    assert_eq!(fast.scan.files, portable.scan.files);
    assert_eq!(fast.scan.bytes, portable.scan.bytes);
    let ids = |plan: &rinse_core::Plan| -> Vec<String> {
        plan.selected
            .iter()
            .map(|item| item.finding_id.clone())
            .collect()
    };
    assert_eq!(ids(&fast), ids(&portable));
}

#[test]
fn auto_choice_is_attributed_to_the_policy() {
    let home = FixtureHome::with_typical_junk();
    let plan = plan_scan(&request(&home, PanelChoice::Auto, WalkerChoice::Fast)).expect("auto");

    assert_eq!(plan.dispatch.chosen_by, ChosenBy::Auto);
    assert_eq!(plan.dispatch.panel, plan.panel);
    assert!(!plan.dispatch.reasons.is_empty());
}

#[test]
fn zero_time_budget_yields_a_partial_plan() {
    let home = FixtureHome::with_typical_junk();
    let plan = plan_scan(&ScanRequest {
        max_seconds: Some(0),
        ..request(&home, PanelChoice::Quick, WalkerChoice::Fast)
    })
    .expect("预算用尽不是错误");

    assert!(plan.scan.partial, "预算为 0 必须标记 partial");
    assert_eq!(plan.scan.targets_scanned, 0);
}

#[test]
fn relative_home_is_rejected() {
    let err = plan_scan(&ScanRequest::new(PathBuf::from("relative/home")))
        .expect_err("相对路径必须被拒绝");
    assert!(matches!(err, EngineError::RelativeHome(_)), "{err:?}");
    assert!(err.to_string().contains("relative/home"), "{err}");
}

#[test]
fn corrupt_config_degrades_to_no_exclusions_with_warning() {
    let home = FixtureHome::with_typical_junk();
    let config_dir = home.path().join("Library/Application Support/Rinse");
    fs::create_dir_all(&config_dir).expect("create config dir");
    fs::write(config_dir.join("config.json"), b"{not json").expect("write corrupt config");

    let plan = plan_scan(&request(&home, PanelChoice::Quick, WalkerChoice::Fast))
        .expect("损坏配置不应阻断扫描");

    assert!(
        plan.scan
            .warnings
            .iter()
            .any(|warning| warning.contains("配置读取失败")),
        "{:?}",
        plan.scan.warnings
    );
    assert_eq!(plan.reclaimable_bytes, 6 * MIB);
}
