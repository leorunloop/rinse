//! 目标表：允许域护栏、面板归属、按实际目录展开。

use std::path::Path;

use rinse_core::{Panel, Risk, TargetSpec, scope};
use rinse_macos::targets_for;
use rinse_testkit::FixtureHome;

fn with_id<'a>(targets: &'a [TargetSpec], id: &str) -> Vec<&'a TargetSpec> {
    targets
        .iter()
        .filter(|target| target.id.as_str() == id)
        .collect()
}

fn only<'a>(targets: &'a [TargetSpec], id: &str) -> &'a TargetSpec {
    let matches = with_id(targets, id);
    assert_eq!(matches.len(), 1, "{id} 应恰好有一条 spec");
    matches[0]
}

#[test]
fn targets_are_all_under_a_sane_home() {
    let home = FixtureHome::empty();
    assert!(
        scope::is_sane_home(home.path()),
        "fixture home 应通过 is_sane_home"
    );
    // 造一条 app-support-caches，让 11 个 id 全部出现在护栏校验里。
    home.create_dir("Library/Application Support/Cache");

    let targets = targets_for(home.path());
    assert_eq!(
        targets.len(),
        13,
        "11 个 id 展开为 13 条 spec（pkg 3 条 + app-support 1 条）"
    );

    for target in &targets {
        assert!(!target.id.as_str().is_empty(), "id 不能为空");
        assert!(!target.title.is_empty(), "title 不能为空");
        assert!(!target.note.is_empty(), "note 不能为空");
        if let Err(err) = scope::ensure_under_home(home.path(), &target.path) {
            panic!("目标 {} 未通过允许域校验：{err}", target.id);
        }
    }

    let mut ids: Vec<&str> = targets.iter().map(|target| target.id.as_str()).collect();
    ids.sort_unstable();
    ids.dedup();
    assert_eq!(
        ids,
        [
            "app-support-caches",
            "homebrew-cache",
            "ios-device-support",
            "pkg-manager-caches",
            "saved-state",
            "simulator-caches",
            "trash",
            "user-caches",
            "user-logs",
            "xcode-archives",
            "xcode-derived",
        ]
    );
}

#[test]
fn panel_membership_matches_the_documented_table() {
    let home = FixtureHome::empty();
    let targets = targets_for(home.path());

    assert_eq!(only(&targets, "user-caches").panels, Panel::ALL);
    assert_eq!(only(&targets, "user-logs").panels, Panel::ALL);
    assert_eq!(
        only(&targets, "saved-state").panels,
        [Panel::Standard, Panel::Heavy]
    );
    assert_eq!(only(&targets, "xcode-archives").panels, [Panel::Heavy]);

    let trash = only(&targets, "trash");
    assert!(trash.panels.is_empty(), "trash 不参与任何面板");
    assert_eq!(trash.risk, Risk::High);
    assert_eq!(trash.path, home.path().join(".Trash"));

    // High 风险的目标一律不得参与任何面板。
    for target in &targets {
        if target.risk == Risk::High {
            assert!(
                target.panels.is_empty(),
                "{} 是 High 却参与了面板",
                target.id
            );
        }
    }

    // Homebrew 缓存物理嵌套在 user-caches 内（由 planner 做嵌套去重）。
    assert!(
        only(&targets, "homebrew-cache")
            .path
            .starts_with(&only(&targets, "user-caches").path)
    );
}

#[test]
fn pkg_manager_caches_expand_into_three_paths() {
    let home = FixtureHome::empty();
    let targets = targets_for(home.path());

    let mut actual: Vec<_> = with_id(&targets, "pkg-manager-caches")
        .into_iter()
        .map(|target| target.path.clone())
        .collect();
    actual.sort();
    let mut expected = vec![
        home.path().join(".cargo/registry/cache"),
        home.path().join(".npm/_cacache"),
        home.path().join("Library/pnpm/store"),
    ];
    expected.sort();
    assert_eq!(actual, expected);
}

#[test]
fn app_support_cache_dirs_expand_into_one_spec_each() {
    let home = FixtureHome::empty();
    let cache = home.create_dir("Library/Application Support/Cache");
    let caches = home.create_dir("Library/Application Support/Caches");
    home.create_dir("Library/Application Support/Cache/nested");
    home.create_dir("Library/Application Support/Noise");

    let targets = targets_for(home.path());
    let app_support = with_id(&targets, "app-support-caches");
    let paths: Vec<_> = app_support
        .iter()
        .map(|target| target.path.clone())
        .collect();
    assert_eq!(paths, [cache, caches], "只展开一级 Cache/Caches 子目录");
    assert!(
        app_support
            .iter()
            .all(|target| target.panels == [Panel::Standard, Panel::Heavy]),
        "app-support-caches 只参与标准洗/强力洗"
    );

    // Application Support 不存在时，该 id 不产出 spec，也不报错。
    let empty_home = FixtureHome::empty();
    assert!(with_id(&targets_for(empty_home.path()), "app-support-caches").is_empty());
}

// ── 风险精化：开发运行时与硬链接仓库不能被默认一键清理误伤 ────────────────

/// 扫一遍真实目标表，把每条候选项按路径找回它的最终风险。
///
/// 这里直接调 `TargetSpec::risk_for`：它就是扫描时算风险的那条路径，
/// 因此断言的是产品行为，而不是目标表里的字面量。
/// 同一 id 可能展开成多条 spec（`pkg-manager-caches` 有 3 条），
/// 所以这里取「第一条带风险覆盖规则的」；没有覆盖时退回到第一条。
fn risk_of(targets: &[TargetSpec], target_id: &str, relative: &str) -> Risk {
    let matches = with_id(targets, target_id);
    assert!(!matches.is_empty(), "{target_id} 至少应有一条 spec");
    matches
        .iter()
        .find(|target| !target.risk_overrides.is_empty())
        .unwrap_or(&matches[0])
        .risk_for(Path::new(relative))
}

#[test]
fn developer_runtimes_and_hardlink_stores_are_caution() {
    let home = FixtureHome::empty();
    let targets = targets_for(home.path());

    // 浏览器运行时二进制：移出后 e2e 测试直接报错，要重新 bootstrap。
    assert_eq!(
        risk_of(&targets, "user-caches", "ms-playwright"),
        Risk::Caution
    );
    assert_eq!(risk_of(&targets, "user-caches", "puppeteer"), Risk::Caution);
    assert_eq!(risk_of(&targets, "user-caches", "Cypress"), Risk::Caution);
    // pnpm 内容寻址仓库：离线装不了包，硬链接共享块也不省。
    assert_eq!(
        risk_of(&targets, "user-caches", "pnpm/store"),
        Risk::Caution
    );
    assert_eq!(
        risk_of(&targets, "pkg-manager-caches", "store"),
        Risk::Caution
    );
}

#[test]
fn ordinary_caches_stay_safe() {
    let home = FixtureHome::empty();
    let targets = targets_for(home.path());

    // 移出后自动静默重建的这一类必须保持 Safe，否则一键清理会把它们也拦下来。
    // 开发工具链缓存（go-build / Codex / gopls 等）不在此列：它们已升为 Caution。
    for relative in ["Google", "com.microsoft.VSCode.ShipIt", "pnpm", "LarkShell"] {
        assert_eq!(
            risk_of(&targets, "user-caches", relative),
            Risk::Safe,
            "{relative} 应保持 Safe"
        );
    }
    assert_eq!(
        risk_of(&targets, "pkg-manager-caches", "_cacache"),
        Risk::Safe
    );
    assert_eq!(risk_of(&targets, "homebrew-cache", "downloads"), Risk::Safe);
    assert_eq!(
        risk_of(&targets, "user-logs", "DiagnosticReports"),
        Risk::Safe
    );
    assert_eq!(risk_of(&targets, "xcode-derived", "App-abc123"), Risk::Safe);
}

#[test]
fn nested_store_under_cache_pnpm_is_caught() {
    let home = FixtureHome::empty();
    let targets = targets_for(home.path());
    // 深浅两种写法都要命中，否则真实目录结构一换就漏。
    assert_eq!(
        risk_of(&targets, "user-caches", "pnpm/store/v11"),
        Risk::Caution
    );
    assert_eq!(
        risk_of(&targets, "user-caches", "PNPM/Store/v11"),
        Risk::Caution
    );
}

#[test]
fn risk_overrides_never_lower_the_target_risk() {
    let home = FixtureHome::empty();
    let targets = targets_for(home.path());
    for target in &targets {
        for rule in &target.risk_overrides {
            assert!(
                rule.risk > target.risk,
                "{} 的规则 {} 没有升险：目标 {:?}，规则 {:?}",
                target.id,
                rule.relative_path,
                target.risk,
                rule.risk
            );
        }
    }
}

#[test]
fn sibling_directories_are_not_caught_by_prefix_rules() {
    let home = FixtureHome::empty();
    let targets = targets_for(home.path());
    // `pnpm` 规则不能误命中 `pnpm-cache` 这类兄弟目录。
    assert_eq!(risk_of(&targets, "user-caches", "pnpm-cache"), Risk::Safe);
    assert_eq!(
        risk_of(&targets, "user-caches", "puppeteer-old"),
        Risk::Safe
    );
}
