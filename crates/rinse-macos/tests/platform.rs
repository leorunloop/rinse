//! `rinse-macos` 的集成测试：全部通过公开 API 使用本 crate 与 `rinse-core` 契约。
//!
//! 覆盖点：
//! - 快/慢 walker 在含嵌套目录、空目录、符号链接、硬链接的 fixture 上总量一致；
//! - 符号链接不跟随、硬链接只计一次、跨设备/深度/时间预算与 `partial` 语义；
//! - 目标表护栏（`is_sane_home` + 每条路径都在 home 下）、`app-support-caches` 展开；
//! - `Info.plist` 解析成功与失败路径；
//! - 残留候选精确命中、报告元数据填充、`total_bytes` 汇总；
//! - `status` / `memory_report` 的数值合法性与诚实 notes。

use std::fs;
use std::os::unix::fs::symlink;
use std::path::Path;

use rinse_core::scope;
use rinse_core::{FdaState, Panel, PressureLevel, Risk, WalkOptions, Walker, WalkerKind};
use rinse_macos::{
    FastWalker, PlatformError, PortableWalker, bundle_info, memory_report, residue_candidates,
    status_for, targets_for, uninstall_report_for_app, uninstall_report_for_id,
};

// ---------------------------------------------------------------------------
// fixture 工具
// ---------------------------------------------------------------------------

fn temp_dir() -> tempfile::TempDir {
    tempfile::tempdir().expect("创建临时目录")
}

/// 写一个指定字节数的文件（自动创建父目录）。
fn write_bytes(path: &Path, len: usize) {
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent).expect("创建父目录");
    }
    fs::write(path, vec![b'x'; len]).expect("写文件");
}

fn walk_with<W: Walker>(walker: &W, root: &Path, opts: &WalkOptions) -> rinse_core::WalkSummary {
    walker.walk(root, opts).expect("遍历不应失败")
}

// ---------------------------------------------------------------------------
// walker 对照
// ---------------------------------------------------------------------------

#[test]
fn walkers_agree_on_fixture_with_nesting_links_and_empty_dirs() {
    let temp = temp_dir();
    let root = temp.path().join("tree");
    write_bytes(&root.join("dir_a/one.bin"), 100);
    write_bytes(&root.join("dir_a/nested/two.bin"), 200);
    write_bytes(&root.join("dir_b/three.bin"), 300);
    fs::create_dir_all(root.join("empty_dir")).expect("空目录");
    write_bytes(&root.join("plain.bin"), 50);
    write_bytes(&root.join("hard1.bin"), 10);
    fs::hard_link(root.join("hard1.bin"), root.join("hard2.bin")).expect("硬链接");
    symlink("plain.bin", root.join("link_to_plain")).expect("符号链接");
    symlink("dir_a", root.join("link_to_dir")).expect("符号链接");

    let opts = WalkOptions::default();
    let fast = walk_with(&FastWalker::default(), &root, &opts);
    let portable = walk_with(&PortableWalker, &root, &opts);

    // 5 个普通文件：one / two / three / plain / hard（硬链接只算一份）。
    assert_eq!(fast.files, 5, "fast 文件数");
    assert_eq!(fast.bytes, 100 + 200 + 300 + 50 + 10, "fast 字节数");
    assert_eq!(
        fast.dirs, 4,
        "fast 目录数：dir_a / nested / dir_b / empty_dir"
    );

    assert_eq!(fast.files, portable.files, "文件数应一致");
    assert_eq!(fast.bytes, portable.bytes, "字节数应一致");
    assert_eq!(fast.dirs, portable.dirs, "目录数应一致");
    assert_eq!(fast.walker, WalkerKind::Fast);
    assert_eq!(portable.walker, WalkerKind::Portable);
    assert!(!fast.partial);
    assert!(!portable.partial);

    // 修改时间口径一致（FastWalker 从 ATTR_CMN_MODTIME 取，Portable 从 metadata 取）。
    assert!(fast.oldest_unix.is_some(), "应记录最早修改时间");
    assert_eq!(fast.oldest_unix, portable.oldest_unix);
    assert_eq!(fast.newest_unix, portable.newest_unix);

    // children 排序且路径集合一致；符号链接不产出 child。
    let fast_paths: Vec<_> = fast.children.iter().map(|child| &child.path).collect();
    let portable_paths: Vec<_> = portable.children.iter().map(|child| &child.path).collect();
    assert_eq!(fast_paths, portable_paths, "children 路径应一致");
    let mut sorted = fast_paths.clone();
    sorted.sort();
    assert_eq!(fast_paths, sorted, "children 必须按路径排序");
    assert!(
        !fast_paths
            .iter()
            .any(|path| path.file_name().is_some_and(|name| name == "link_to_dir")),
        "符号链接不应出现在 children 里"
    );
    let child_bytes: u64 = fast.children.iter().map(|child| child.bytes).sum();
    assert_eq!(child_bytes, fast.bytes, "children 字节之和应等于总量");
}

#[test]
fn symlinks_are_never_followed() {
    let outside = temp_dir();
    write_bytes(&outside.path().join("big.bin"), 1_000_000);

    let temp = temp_dir();
    let root = temp.path().join("root");
    write_bytes(&root.join("inner.txt"), 42);
    symlink(outside.path(), root.join("outside_dir_link")).expect("目录符号链接");
    symlink(outside.path().join("big.bin"), root.join("big_file_link")).expect("文件符号链接");

    let opts = WalkOptions::default();
    for summary in [
        walk_with(&FastWalker::default(), &root, &opts),
        walk_with(&PortableWalker, &root, &opts),
    ] {
        assert_eq!(summary.files, 1, "只应计入普通文件");
        assert_eq!(summary.bytes, 42, "符号链接目标不计字节");
        assert_eq!(summary.dirs, 0);
        assert_eq!(summary.children.len(), 1, "只有 inner.txt 一个 child");
    }
}

#[test]
fn hardlinks_are_counted_exactly_once() {
    let temp = temp_dir();
    let root = temp.path().join("root");
    let first = root.join("h1.bin");
    write_bytes(&first, 1024);
    fs::hard_link(&first, root.join("h2.bin")).expect("硬链接 2");
    fs::hard_link(&first, root.join("h3.bin")).expect("硬链接 3");
    write_bytes(&root.join("other.bin"), 512);

    let opts = WalkOptions::default();
    for summary in [
        walk_with(&FastWalker::default(), &root, &opts),
        walk_with(&PortableWalker, &root, &opts),
    ] {
        assert_eq!(summary.files, 2, "三份硬链接 + 一个普通文件 → 2 个文件");
        assert_eq!(summary.bytes, 1024 + 512, "硬链接数据只计一次");
        let child_bytes: u64 = summary.children.iter().map(|child| child.bytes).sum();
        assert_eq!(child_bytes, summary.bytes);
    }
}

#[test]
fn missing_root_returns_empty_summary_without_error() {
    let temp = temp_dir();
    let missing = temp.path().join("does-not-exist");

    let opts = WalkOptions::default();
    let fast = walk_with(&FastWalker::default(), &missing, &opts);
    let portable = walk_with(&PortableWalker, &missing, &opts);

    for summary in [&fast, &portable] {
        assert_eq!(summary.files, 0);
        assert_eq!(summary.dirs, 0);
        assert_eq!(summary.bytes, 0);
        assert!(summary.children.is_empty());
        assert_eq!(summary.root, missing);
        assert!(!summary.partial);
    }
    assert_eq!(fast.walker, WalkerKind::Fast);
    assert_eq!(portable.walker, WalkerKind::Portable);
}

#[test]
fn max_depth_matches_walkdir_semantics() {
    let temp = temp_dir();
    let root = temp.path().join("root");
    write_bytes(&root.join("a.txt"), 10);
    write_bytes(&root.join("sub/b.txt"), 20);
    write_bytes(&root.join("sub/deep/c.txt"), 30);

    let expected = [
        (0_usize, 0_u64, 0_u64, 0_u64),
        (1, 1, 1, 10),
        (2, 2, 2, 30),
        (3, 3, 2, 60),
    ];
    for (max_depth, files, dirs, bytes) in expected {
        let opts = WalkOptions {
            max_depth: Some(max_depth),
            ..WalkOptions::default()
        };
        let fast = walk_with(&FastWalker::default(), &root, &opts);
        let portable = walk_with(&PortableWalker, &root, &opts);
        assert_eq!(fast.files, files, "max_depth={max_depth} fast 文件数");
        assert_eq!(
            portable.files, fast.files,
            "max_depth={max_depth} 文件数应一致"
        );
        assert_eq!(fast.dirs, dirs, "max_depth={max_depth} fast 目录数");
        assert_eq!(
            portable.dirs, fast.dirs,
            "max_depth={max_depth} 目录数应一致"
        );
        assert_eq!(fast.bytes, bytes, "max_depth={max_depth} fast 字节数");
        assert_eq!(
            portable.bytes, fast.bytes,
            "max_depth={max_depth} 字节数应一致"
        );
    }
}

#[test]
fn max_seconds_zero_finishes_gracefully_with_partial_flag() {
    let temp = temp_dir();
    let root = temp.path().join("root");
    write_bytes(&root.join("a.bin"), 10);
    write_bytes(&root.join("sub/b.bin"), 20);

    let opts = WalkOptions {
        max_seconds: Some(0),
        ..WalkOptions::default()
    };
    let fast = walk_with(&FastWalker::default(), &root, &opts);
    let portable = walk_with(&PortableWalker, &root, &opts);
    assert!(fast.partial, "时间预算到点必须置 partial=true");
    assert!(portable.partial, "时间预算到点必须置 partial=true");
    assert!(fast.elapsed_ms < 5_000, "时间预算到点应立即收尾");
}

// ---------------------------------------------------------------------------
// 目标表
// ---------------------------------------------------------------------------

#[test]
fn targets_are_all_under_a_sane_home() {
    let temp = temp_dir();
    let home = temp.path();
    assert!(
        scope::is_sane_home(home),
        "fixture home 应通过 is_sane_home"
    );
    // 造一条 app-support-caches，让 11 个 id 全部出现在护栏校验里。
    fs::create_dir_all(home.join("Library/Application Support/Cache")).expect("缓存目录");

    let targets = targets_for(home);
    assert_eq!(
        targets.len(),
        13,
        "11 个 id 展开为 13 条 spec（pkg 3 条 + app-support 1 条）"
    );

    for target in &targets {
        assert!(!target.id.as_str().is_empty(), "id 不能为空");
        assert!(!target.display_zh.is_empty(), "display_zh 不能为空");
        assert!(
            target.path.starts_with(home),
            "目标路径必须在 home 下：{}",
            target.path.display()
        );
        scope::ensure_under_home(home, &target.path)
            .unwrap_or_else(|err| panic!("目标 {} 未通过允许域校验：{err}", target.id));
    }

    // 11 个稳定 id。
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

    // 面板归属：user-caches 与 user-logs 四个面板全参与；trash 永不参与。
    let by_id = |id: &str| {
        targets
            .iter()
            .find(|target| target.id.as_str() == id)
            .expect("目标存在")
    };
    assert_eq!(by_id("user-caches").panels, Panel::ALL.to_vec());
    assert_eq!(by_id("user-logs").panels, Panel::ALL.to_vec());
    assert_eq!(
        by_id("saved-state").panels,
        vec![Panel::Standard, Panel::Heavy]
    );
    assert_eq!(by_id("xcode-archives").panels, vec![Panel::Heavy]);
    assert!(by_id("trash").panels.is_empty(), "trash 不参与任何面板");
    assert_eq!(by_id("trash").risk, Risk::High);
    assert_eq!(by_id("trash").path, home.join(".Trash"));

    // Homebrew 缓存物理嵌套在 user-caches 内（由 planner 做嵌套去重）。
    assert!(
        by_id("homebrew-cache")
            .path
            .starts_with(&by_id("user-caches").path)
    );

    // pkg-manager-caches 三条 spec 同 id 不同 path。
    let pkg: Vec<_> = targets
        .iter()
        .filter(|target| target.id.as_str() == "pkg-manager-caches")
        .collect();
    assert_eq!(pkg.len(), 3);
    let expected_pkg = [
        home.join(".cargo/registry/cache"),
        home.join(".npm/_cacache"),
        home.join("Library/pnpm/store"),
    ];
    let mut actual_pkg: Vec<_> = pkg.iter().map(|target| target.path.clone()).collect();
    actual_pkg.sort();
    let mut expected_pkg = expected_pkg.to_vec();
    expected_pkg.sort();
    assert_eq!(actual_pkg, expected_pkg);
}

#[test]
fn app_support_cache_dirs_expand_into_one_spec_each() {
    let temp = temp_dir();
    let home = temp.path();
    let support = home.join("Library/Application Support");
    fs::create_dir_all(support.join("Cache/nested")).expect("Cache 子目录");
    fs::create_dir_all(support.join("Caches/other")).expect("Caches 子目录");
    fs::create_dir_all(support.join("Noise")).expect("非缓存子目录");

    let targets = targets_for(home);
    let app_support: Vec<_> = targets
        .iter()
        .filter(|target| target.id.as_str() == "app-support-caches")
        .collect();
    let mut paths: Vec<_> = app_support
        .iter()
        .map(|target| target.path.clone())
        .collect();
    paths.sort();
    assert_eq!(
        paths,
        vec![support.join("Cache"), support.join("Caches")],
        "只展开一级 Cache/Caches 子目录"
    );
    assert!(
        app_support
            .iter()
            .all(|target| target.panels == vec![Panel::Standard, Panel::Heavy]),
        "app-support-caches 只参与标准洗/强力洗"
    );

    // Application Support 不存在时，该 id 不产出 spec，也不报错。
    let empty_home = temp_dir();
    let empty_targets = targets_for(empty_home.path());
    assert!(
        empty_targets
            .iter()
            .all(|target| target.id.as_str() != "app-support-caches")
    );
}

// ---------------------------------------------------------------------------
// Info.plist
// ---------------------------------------------------------------------------

const PLIST_XML: &str = r#"<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>com.example.demo</string>
  <key>CFBundleDisplayName</key><string>演示应用</string>
  <key>CFBundleName</key><string>DemoApp</string>
  <key>CFBundleShortVersionString</key><string>1.2.3</string>
  <key>CFBundleVersion</key><string>45</string>
</dict>
</plist>
"#;

fn make_app(root: &Path, plist: Option<&str>) -> std::path::PathBuf {
    let app = root.join("Demo.app");
    fs::create_dir_all(app.join("Contents")).expect("Contents 目录");
    if let Some(plist) = plist {
        fs::write(app.join("Contents/Info.plist"), plist).expect("Info.plist");
    }
    app
}

#[test]
fn bundle_info_reads_identity_name_and_version() {
    let temp = temp_dir();
    let app = make_app(temp.path(), Some(PLIST_XML));

    let info = bundle_info(&app).expect("应能解析 Info.plist");
    assert_eq!(info.id, "com.example.demo");
    assert_eq!(
        info.name, "演示应用",
        "CFBundleDisplayName 优先于 CFBundleName"
    );
    assert_eq!(info.version, "1.2.3", "短版本号优先");
    assert_eq!(info.path, app);
}

#[test]
fn bundle_info_rejects_missing_plist_and_missing_identifier() {
    let temp = temp_dir();
    let no_plist = make_app(temp.path(), None);
    let err = bundle_info(&no_plist).expect_err("缺 Info.plist 应报错");
    assert!(
        matches!(err, PlatformError::NotABundle { .. }),
        "缺 Info.plist → NotABundle，实际：{err:?}"
    );

    let no_id_home = temp_dir();
    let plist = PLIST_XML.replace(
        "<key>CFBundleIdentifier</key><string>com.example.demo</string>",
        "",
    );
    let no_id = make_app(no_id_home.path(), Some(&plist));
    let err = bundle_info(&no_id).expect_err("缺 CFBundleIdentifier 应报错");
    assert!(
        matches!(err, PlatformError::NotABundle { .. }),
        "缺 CFBundleIdentifier → NotABundle，实际：{err:?}"
    );

    let broken_home = temp_dir();
    let broken = make_app(broken_home.path(), Some("<plist><dict>"));
    let err = bundle_info(&broken).expect_err("坏 plist 应报错");
    assert!(
        matches!(err, PlatformError::Plist { .. }),
        "坏 plist → Plist，实际：{err:?}"
    );
}

// ---------------------------------------------------------------------------
// 卸载残留
// ---------------------------------------------------------------------------

const BUNDLE_ID: &str = "com.example.demo";

/// 构造 9 类位置中的 8 类（系统域 `/Library` 不在 M1 范围内）的残留 fixture。
fn seed_residue(home: &Path) {
    write_bytes(&home.join("Library/LaunchAgents/com.example.demo.plist"), 7);
    write_bytes(
        &home.join("Library/Application Support/com.example.demo/data.bin"),
        200,
    );
    write_bytes(&home.join("Library/Preferences/com.example.demo.plist"), 5);
    write_bytes(&home.join("Library/Caches/com.example.demo/cache.bin"), 100);
    write_bytes(
        &home.join("Library/Containers/com.example.demo/Data/tmp.bin"),
        50,
    );
    write_bytes(
        &home.join("Library/Group Containers/group.com.example.demo/shared.bin"),
        30,
    );
    write_bytes(
        &home.join("Library/Saved Application State/com.example.demo.savedState/state.bin"),
        20,
    );
    write_bytes(&home.join("Library/Logs/com.example.demo/run.log"), 10);

    // 不应命中的近似名字（不做模糊匹配）。
    write_bytes(
        &home.join("Library/Preferences/com.example.demo.helper.plist"),
        9,
    );
    write_bytes(&home.join("Library/Caches/com.example.demo2/cache.bin"), 11);
}

#[test]
fn residue_candidates_match_exact_bundle_id_only() {
    let temp = temp_dir();
    let home = temp.path();
    seed_residue(home);

    let candidates = residue_candidates(BUNDLE_ID, home);
    assert_eq!(candidates.len(), 8, "8 类 home 内残留各命中一条");
    assert!(
        candidates
            .iter()
            .all(|candidate| candidate.path.starts_with(home)),
        "M1 的每条候选都必须在 $HOME 内"
    );
    assert!(
        candidates
            .iter()
            .all(|candidate| !candidate.path.to_string_lossy().contains(".helper")),
        "近似名字不应命中"
    );

    let mut categories: Vec<&str> = candidates
        .iter()
        .map(|candidate| candidate.category.as_str())
        .collect();
    categories.sort_unstable();
    categories.dedup();
    assert_eq!(
        categories,
        [
            "application_support",
            "caches",
            "containers",
            "group_containers",
            "launch_agent",
            "logs",
            "preferences",
            "saved_state",
        ]
    );
    assert!(
        categories
            .iter()
            .all(|category| *category != "launch_daemon")
    );

    let total: u64 = candidates.iter().map(|candidate| candidate.bytes).sum();
    assert_eq!(total, 7 + 200 + 5 + 100 + 50 + 30 + 20 + 10);

    let report = uninstall_report_for_id(BUNDLE_ID, home);
    assert_eq!(report.bundle_id, BUNDLE_ID);
    assert_eq!(report.bundle_name, None);
    assert_eq!(report.bundle_version, None);
    assert_eq!(report.bundle_path, None);
    assert_eq!(report.total_bytes, total);
    // fixture home 没有 Mail/Safari → FDA 探测为 Unknown（非 Granted），报告要提示 0 B 可能只是读不到。
    assert!(
        report
            .notes
            .iter()
            .any(|note| note.contains("完全磁盘访问")),
        "无 FDA 时应提示 0 B 可能只是读不到"
    );
}

#[test]
fn uninstall_report_for_app_fills_bundle_metadata() {
    let temp = temp_dir();
    let home = temp.path().join("home");
    fs::create_dir_all(&home).expect("home");
    seed_residue(&home);
    let app = make_app(&temp.path().join("apps"), Some(PLIST_XML));

    let report = uninstall_report_for_app(&app, &home).expect("应能生成报告");
    assert_eq!(report.bundle_id, BUNDLE_ID);
    assert_eq!(report.bundle_name.as_deref(), Some("演示应用"));
    assert_eq!(report.bundle_version.as_deref(), Some("1.2.3"));
    assert_eq!(report.bundle_path.as_deref(), Some(app.as_path()));
    let expected_total: u64 = report
        .candidates
        .iter()
        .map(|candidate| candidate.bytes)
        .sum();
    assert_eq!(report.total_bytes, expected_total);
    assert!(report.total_bytes > 0);
    assert!(
        report
            .notes
            .iter()
            .any(|note| note.contains("完全磁盘访问"))
    );
}

// ---------------------------------------------------------------------------
// 系统状态
// ---------------------------------------------------------------------------

#[test]
fn stats_are_plausible_and_honest() {
    let temp = temp_dir();
    let home = temp.path();

    let status = status_for(home).expect("status 采集不应失败");
    assert_eq!(status.home, home);
    assert!(status.disk.total_bytes > 0, "磁盘总量应大于 0");
    assert!(
        status.disk.free_bytes <= status.disk.total_bytes,
        "可用空间不应超过总量"
    );
    assert!((0.0..=100.0).contains(&status.disk.free_percent()));
    assert!(!status.disk.volume.is_empty(), "卷名不应为空");
    assert!(status.memory.total_bytes > 0, "内存总量应大于 0");
    assert!((0.0..=100.0).contains(&status.memory.free_percent));
    assert!(matches!(
        status.memory.pressure,
        PressureLevel::Normal | PressureLevel::Warning | PressureLevel::Critical
    ));
    assert!(matches!(
        status.full_disk_access,
        FdaState::Granted | FdaState::Denied | FdaState::Unknown
    ));

    let report = memory_report().expect("drain 报告不应失败");
    assert_eq!(report.memory.total_bytes, status.memory.total_bytes);
    assert!(report.notes.len() >= 3);
    assert!(
        report.notes.iter().any(|note| note.contains("不执行")),
        "notes 必须诚实说明不执行任何释放动作"
    );
}
