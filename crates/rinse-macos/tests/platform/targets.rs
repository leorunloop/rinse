//! 目标表：允许域护栏、面板归属、按实际目录展开。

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
