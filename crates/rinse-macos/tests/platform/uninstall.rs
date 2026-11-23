//! 卸载残留：精确匹配、类别齐全、报告内容。

use rinse_core::ResidueCategory;
use rinse_macos::{residue_candidates, uninstall_report_for_app, uninstall_report_for_id};
use rinse_testkit::FixtureHome;

use crate::support::{BUNDLE_ID, PLIST_XML, make_app};

/// 8 类位置各放一份残留，字节数之和见 [`SEEDED_BYTES`]；另放两个不该命中的近似名字。
fn seed_residue(home: &FixtureHome) {
    home.write_file("Library/LaunchAgents/com.example.demo.plist", 7);
    home.write_file("Library/Application Support/com.example.demo/data.bin", 200);
    home.write_file("Library/Preferences/com.example.demo.plist", 5);
    home.write_file("Library/Caches/com.example.demo/cache.bin", 100);
    home.write_file("Library/Containers/com.example.demo/Data/tmp.bin", 50);
    home.write_file(
        "Library/Group Containers/group.com.example.demo/shared.bin",
        30,
    );
    home.write_file(
        "Library/Saved Application State/com.example.demo.savedState/state.bin",
        20,
    );
    home.write_file("Library/Logs/com.example.demo/run.log", 10);

    // 不做模糊匹配：这两个不应命中。
    home.write_file("Library/Preferences/com.example.demo.helper.plist", 9);
    home.write_file("Library/Caches/com.example.demo2/cache.bin", 11);
}

const SEEDED_BYTES: u64 = 7 + 200 + 5 + 100 + 50 + 30 + 20 + 10;

#[test]
fn residue_candidates_match_exact_bundle_id_only() {
    let home = FixtureHome::empty();
    seed_residue(&home);

    let candidates = residue_candidates(BUNDLE_ID, home.path());
    assert!(
        candidates
            .iter()
            .all(|candidate| candidate.path.starts_with(home.path())),
        "每条候选都必须在 $HOME 内"
    );
    assert!(
        candidates.iter().all(|candidate| {
            let path = candidate.path.to_string_lossy();
            !path.contains(".helper") && !path.contains("demo2")
        }),
        "近似名字不应命中"
    );

    // 每个类别恰好命中一条。
    for category in ResidueCategory::ALL {
        let hits = candidates
            .iter()
            .filter(|candidate| candidate.category == category)
            .count();
        assert_eq!(hits, 1, "{category:?}");
    }
    assert_eq!(candidates.len(), ResidueCategory::ALL.len());
    assert!(
        candidates.is_sorted_by(|left, right| left.path <= right.path),
        "候选按路径排序"
    );

    let total: u64 = candidates.iter().map(|candidate| candidate.bytes).sum();
    assert_eq!(total, SEEDED_BYTES);
}

#[test]
fn report_for_id_leaves_bundle_metadata_empty() {
    let home = FixtureHome::empty();
    seed_residue(&home);

    let report = uninstall_report_for_id(BUNDLE_ID, home.path());
    assert_eq!(report.bundle_id, BUNDLE_ID);
    assert_eq!(report.bundle_name, None);
    assert_eq!(report.bundle_version, None);
    assert_eq!(report.bundle_path, None);
    assert_eq!(report.total_bytes, SEEDED_BYTES);
    // fixture home 没有 Mail/Safari → FDA 探测为 Unknown（非 Granted），
    // 报告要提示 0 B 可能只是读不到。
    assert!(
        report
            .notes
            .iter()
            .any(|note| note.contains("完全磁盘访问")),
        "{:?}",
        report.notes
    );
}

#[test]
fn report_without_candidates_carries_no_permission_note() {
    let home = FixtureHome::empty();
    let report = uninstall_report_for_id(BUNDLE_ID, home.path());
    assert!(report.candidates.is_empty());
    assert!(
        !report
            .notes
            .iter()
            .any(|note| note.contains("完全磁盘访问")),
        "没有候选时不需要解释 0 B：{:?}",
        report.notes
    );
}

#[test]
fn report_for_app_fills_bundle_metadata() {
    let home = FixtureHome::empty();
    seed_residue(&home);
    let apps = FixtureHome::empty();
    let app = make_app(apps.path(), Some(PLIST_XML));

    let report = uninstall_report_for_app(&app, home.path()).expect("应能生成报告");
    assert_eq!(report.bundle_id, BUNDLE_ID);
    assert_eq!(report.bundle_name.as_deref(), Some("演示应用"));
    assert_eq!(report.bundle_version.as_deref(), Some("1.2.3"));
    assert_eq!(report.bundle_path.as_deref(), Some(app.as_path()));
    assert_eq!(report.total_bytes, SEEDED_BYTES);
}
