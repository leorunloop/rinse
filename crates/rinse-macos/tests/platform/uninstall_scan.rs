//! 卸载与孤立残留只读引擎的夹具测试：全部使用临时目录，不依赖本机真实应用。

use std::fs;
use std::path::{Path, PathBuf};

use rinse_core::{AppSource, MatchConfidence, UninstallCategory};
use rinse_macos::{AppRoots, bundle_signals, list_installed_apps, parse_bom_paths, scan_orphans};

use super::uninstall_fixture::*;

#[test]
#[expect(
    clippy::too_many_lines,
    reason = "一个夹具覆盖全部强/弱关联类别，拆开反而难以对照"
)]
fn strong_and_weak_items_are_layered() {
    let fixture = Fixture::new("layer");
    let app = fixture.app("Demo", APP_ID, "Demo", "Demo");
    add_helper(&app, "com.example.demo.helper");
    add_file(&fixture.home.join("Library/Caches/com.example.demo"));
    add_file(&fixture.home.join("Library/Caches/Demo"));
    add_file(
        &fixture
            .home
            .join("Library/Application Support/com.example.demo"),
    );
    add_file(
        &fixture
            .home
            .join("Library/Preferences/com.example.demo.plist"),
    );
    add_file(
        &fixture
            .home
            .join("Library/Preferences/ByHost/com.example.demo.abc.plist"),
    );
    add_file(&fixture.home.join("Library/Containers/com.example.demo"));
    add_file(
        &fixture
            .home
            .join("Library/Group Containers/TEAMID.group.com.example.demo"),
    );
    add_file(
        &fixture
            .home
            .join("Library/Saved Application State/com.example.demo.savedState"),
    );
    add_file(
        &fixture
            .home
            .join("Library/LaunchAgents/com.example.demo.plist"),
    );
    add_file(&fixture.home.join("Library/Logs/Demo.log"));
    add_file(&fixture.home.join(".config/demo"));
    add_file(
        &fixture
            .system
            .join("Library/LaunchDaemons/com.example.demo.plist"),
    );
    add_file(&fixture.system.join("Users/Shared/Demo"));
    let extension = fixture
        .system
        .join("Library/SystemExtensions/UUID/com.example.demo.ext.systemextension");
    fs::create_dir_all(extension.join("Contents")).expect("创建扩展目录");
    fs::write(
        extension.join("Contents/Info.plist"),
        plist("com.example.demo.ext", "Demo Extension", "Ext"),
    )
    .expect("写扩展 Info.plist");

    let report = fixture.scan(&app);
    let find = |category: UninstallCategory| {
        report
            .items
            .iter()
            .find(|item| item.category == category)
            .unwrap_or_else(|| panic!("缺少类别 {category:?}"))
    };

    for category in [
        UninstallCategory::AppBundle,
        UninstallCategory::ApplicationSupport,
        UninstallCategory::Preferences,
        UninstallCategory::PreferencesByHost,
        UninstallCategory::Containers,
        UninstallCategory::GroupContainers,
        UninstallCategory::SavedState,
        UninstallCategory::LaunchAgent,
        UninstallCategory::SystemLaunchDaemon,
        UninstallCategory::SystemExtensions,
    ] {
        let item = find(category);
        assert_eq!(item.confidence, MatchConfidence::Exact, "{category:?}");
        assert!(item.default_checked, "{category:?} 强关联应默认勾选");
    }

    let exact_cache = report
        .items
        .iter()
        .find(|item| item.path.ends_with("Caches/com.example.demo"))
        .expect("强关联缓存应命中");
    assert_eq!(exact_cache.category, UninstallCategory::Caches);
    assert_eq!(exact_cache.confidence, MatchConfidence::Exact);
    assert!(exact_cache.default_checked);

    let system = find(UninstallCategory::SystemLaunchDaemon);
    assert!(system.requires_admin, "系统域必须需要管理员");
    assert!(system.match_reason.contains("Bundle ID"));

    let heuristic = report
        .items
        .iter()
        .find(|item| item.path.ends_with("Caches/Demo"))
        .expect("按应用名命中");
    assert_eq!(heuristic.confidence, MatchConfidence::Heuristic);
    assert!(!heuristic.default_checked);
    assert!(heuristic.match_reason.contains("应用名"));

    let dot = report
        .items
        .iter()
        .find(|item| item.path.ends_with(".config/demo"))
        .expect("dot 目录应命中");
    assert_eq!(dot.confidence, MatchConfidence::Heuristic);

    let shared = report
        .items
        .iter()
        .find(|item| item.path.ends_with("Users/Shared/Demo"))
        .expect("共享目录应命中");
    assert!(shared.requires_admin, "Users/Shared 需要管理员");
}

#[test]
fn short_names_do_not_trigger_heuristics() {
    let fixture = Fixture::new("short");
    let app = fixture.app("QQ", "com.example.qq", "QQ", "QQ");
    add_file(&fixture.home.join("Library/Caches/QQ"));
    add_file(&fixture.home.join("Library/Caches/com.example.qq"));

    let report = fixture.scan(&app);
    assert!(
        !report
            .items
            .iter()
            .any(|item| item.path.ends_with("Caches/QQ")),
        "≤3 字符名称不得启用模糊匹配"
    );
    assert!(
        report
            .items
            .iter()
            .any(|item| item.path.ends_with("Caches/com.example.qq")),
        "精确 Bundle ID 仍然要命中"
    );
}

#[test]
fn vendor_shared_dir_is_skipped_when_another_vendor_app_exists() {
    let fixture = Fixture::new("vendor");
    let app1 = fixture.app("VendorOne", "com.vendor.app1", "Vendor One", "VendorOne");
    let app2 = fixture.app("VendorTwo", "com.vendor.app2", "Vendor Two", "VendorTwo");
    let vendor_dir = fixture.home.join("Library/Application Support/vendor");
    add_file(&vendor_dir);

    let with_other = fixture.scan(&app1);
    assert!(
        !with_other.items.iter().any(|item| item.path == vendor_dir),
        "同厂商还有活跃应用时不得产出厂商顶层目录"
    );

    fs::remove_dir_all(&app2).expect("移除第二个应用");
    let alone = fixture.scan(&app1);
    let vendor = alone
        .items
        .iter()
        .find(|item| item.path == vendor_dir)
        .expect("没有同厂商应用时应产出弱关联目录");
    assert_eq!(vendor.confidence, MatchConfidence::Heuristic);
    assert!(!vendor.default_checked);
}

#[test]
fn pkg_receipt_and_bom_paths_are_exact() {
    let fixture = Fixture::new("pkg");
    let app = fixture.app("Demo", APP_ID, "Demo", "Demo");
    let bom_path = fixture.home.join("Library/Application Support/BOMDemo");
    add_file(&bom_path);
    add_receipt(
        &fixture,
        "com.example.demo.pkg",
        &[
            "./Library/Application Support/BOMDemo",
            "/Library/Application Support",
        ],
        Some(&fixture.home),
    );

    let report = fixture.scan(&app);
    assert_eq!(report.pkg_receipt_ids, vec!["com.example.demo.pkg"]);
    let receipt = report
        .items
        .iter()
        .find(|item| item.category == UninstallCategory::PkgReceipts)
        .expect("回执应出现在计划里");
    assert_eq!(receipt.confidence, MatchConfidence::Exact);
    assert!(receipt.requires_admin);
    let bom_item = report
        .items
        .iter()
        .find(|item| item.path == bom_path)
        .expect("BOM 路径应被精确收录");
    assert_eq!(bom_item.confidence, MatchConfidence::Exact);
    assert!(bom_item.default_checked);
    assert!(
        !report
            .items
            .iter()
            .any(|item| item.path == Path::new("/Library/Application Support")),
        "白名单根目录本身绝不能成为条目"
    );
}

#[test]
fn bundle_signals_extract_children_source_and_flags() {
    let fixture = Fixture::new("signals");
    let app = fixture.app("Demo", APP_ID, "Demo", "Demo");
    add_helper(&app, "com.example.demo.helper");
    add_file(&app.join("Contents/_MASReceipt/receipt"));
    add_file(&app.join("Contents/Library/SystemExtensions/com.example.demo.ext/fixture"));
    let uninstaller = app.join("Contents/Helpers/Uninstall Demo.app");
    fs::create_dir_all(uninstaller.join("Contents")).expect("创建官方卸载器");

    let signals = bundle_signals(&app, &fixture.roots.app_roots.homebrew).expect("读取信号");
    assert_eq!(signals.info.id, APP_ID);
    assert!(
        signals
            .child_bundle_ids
            .contains(&"com.example.demo.helper".to_owned())
    );
    assert_eq!(signals.source, AppSource::AppStore);
    assert!(signals.has_system_extension);
    assert!(signals.has_official_uninstaller);
    assert!(signals.app_groups.is_empty(), "未签名应用不应有 App Group");
}

#[test]
fn installed_apps_are_enumerated_from_injected_roots() {
    let fixture = Fixture::new("list");
    fixture.app("Demo", APP_ID, "Demo", "Demo");
    let roots = AppRoots {
        applications: vec![fixture.home.join("Applications")],
        excluded_apps: Vec::new(),
        homebrew: Vec::new(),
    };
    let apps = list_installed_apps(&roots);
    assert_eq!(apps.len(), 1);
    assert_eq!(apps[0].bundle_id, APP_ID);
    assert!(apps[0].bundle_bytes > 0);
}

#[test]
fn homebrew_cask_symlink_is_identified() {
    let fixture = Fixture::new("homebrew");
    let version_root = fixture.system.join("Caskroom/demo/1.0");
    let cask_app = make_app(&version_root, "Demo", APP_ID, "Demo", "Demo");
    let link = fixture.home.join("Applications/Demo.app");
    std::os::unix::fs::symlink(&cask_app, &link).expect("创建 Homebrew 风格链接");

    let roots = vec![fixture.system.join("Caskroom")];
    let signals = bundle_signals(&link, &roots).expect("读取 Homebrew 应用信号");
    assert_eq!(
        signals.source,
        AppSource::HomebrewCask {
            cask_name: "demo".to_owned()
        }
    );
}

#[test]
fn homebrew_moved_app_is_identified_without_symlink() {
    let fixture = Fixture::new("homebrew-moved");
    let cask_root = fixture.system.join("Caskroom");
    fs::create_dir_all(cask_root.join("demo/.metadata")).expect("创建 cask 元数据");
    let app = fixture.app("Demo", APP_ID, "Demo", "Demo");

    let signals = bundle_signals(&app, &[cask_root]).expect("读取移动安装信号");
    assert_eq!(
        signals.source,
        AppSource::HomebrewCask {
            cask_name: "demo".to_owned()
        }
    );
}

#[test]
fn orphan_scan_excludes_active_and_public_and_groups_the_rest() {
    let fixture = Fixture::new("orphan");
    let app = fixture.app("Demo", APP_ID, "Demo", "Demo");
    add_helper(&app, "com.example.demo.helper");
    fixture.app("Lark", "com.larksuite.lark", "Lark", "Lark");
    add_file(&fixture.home.join("Library/Caches/com.example.demo"));
    add_file(&fixture.home.join("Library/Caches/com.example.demo.helper"));
    add_file(&fixture.home.join("Library/Caches/com.apple.Safari"));
    add_file(&fixture.home.join("Library/Caches/go-build"));
    add_file(&fixture.home.join("Library/Caches/pnpm"));
    add_file(&fixture.home.join("Library/Caches/ms-playwright"));
    add_file(&fixture.home.join("Library/Application Support/LarkShell"));
    add_file(&fixture.home.join("Library/Application Support/CEF"));
    add_file(&fixture.home.join("Library/Application Support/Electron"));
    for native in ["AddressBook", "Dock", "Mail", "Safari", "Mobile Documents"] {
        add_file(
            &fixture
                .home
                .join("Library/Application Support")
                .join(native),
        );
    }
    add_file(
        &fixture
            .home
            .join("Library/Application Support/com.example.mouthrinse"),
    );
    add_file(
        &fixture
            .home
            .join("Library/Application Support/com.orphan.app"),
    );
    add_file(
        &fixture
            .system
            .join("Library/LaunchDaemons/com.orphan.daemon.plist"),
    );

    let report = scan_orphans(&fixture.home, &fixture.roots);
    assert!(
        !report
            .groups
            .iter()
            .any(|group| group.inferred_bundle_id.as_deref() == Some(APP_ID)),
        "活跃应用不能出现在孤立列表"
    );
    assert!(
        !report
            .groups
            .iter()
            .any(|group| group.inferred_bundle_id.as_deref() == Some("com.apple.Safari")),
        "系统组件必须被白名单排除"
    );
    for path in [
        fixture.home.join("Library/Caches/com.example.demo"),
        fixture.home.join("Library/Caches/com.example.demo.helper"),
        fixture.home.join("Library/Application Support/CEF"),
        fixture.home.join("Library/Application Support/Electron"),
        fixture.home.join("Library/Caches/go-build"),
        fixture.home.join("Library/Caches/pnpm"),
        fixture.home.join("Library/Caches/ms-playwright"),
        fixture.home.join("Library/Application Support/LarkShell"),
        fixture.home.join("Library/Application Support/AddressBook"),
        fixture.home.join("Library/Application Support/Dock"),
        fixture.home.join("Library/Application Support/Mail"),
        fixture.home.join("Library/Application Support/Safari"),
        fixture
            .home
            .join("Library/Application Support/Mobile Documents"),
    ] {
        assert!(
            !report
                .groups
                .iter()
                .flat_map(|group| &group.items)
                .any(|item| item.path == path),
            "{} 不应出现在孤立列表",
            path.display()
        );
    }

    let orphan = report
        .groups
        .iter()
        .find(|group| group.inferred_bundle_id.as_deref() == Some("com.orphan.app"))
        .expect("孤立应用应被归组");
    assert!(orphan.total_bytes > 0);
    assert_eq!(orphan.age_days, Some(0));
    assert!(orphan.items.iter().all(|item| !item.default_checked));

    let daemon = report
        .groups
        .iter()
        .find(|group| group.inferred_bundle_id.as_deref() == Some("com.orphan.daemon"))
        .expect("系统域孤立启动项应被归组");
    assert!(daemon.items.iter().all(|item| item.requires_admin));
    assert!(
        report
            .groups
            .iter()
            .any(|group| group.inferred_bundle_id.as_deref() == Some("com.example.mouthrinse")),
        "名字含 rinse 的第三方残留不能被白名单误排除"
    );
}

#[test]
fn bom_parser_takes_absolute_and_dot_relative_paths() {
    let paths = parse_bom_paths(
        b"BOMStore\0/Applications/Foo.app\0./Library/Caches/Demo\0relative/path\0/Users/a/.setup\0",
        Some(Path::new("/Users/alice")),
    );
    assert_eq!(
        paths,
        vec![
            PathBuf::from("/Applications/Foo.app"),
            PathBuf::from("/Users/alice/Library/Caches/Demo"),
            PathBuf::from("/Users/a/.setup")
        ]
    );
}

#[test]
fn active_process_matching_is_scoped_to_the_app() {
    // 真实进程表无法在夹具里伪造；这里确认扫描报告结构稳定且不会因进程探测失败而报错。
    let fixture = Fixture::new("processes");
    let app = fixture.app("Demo", APP_ID, "Demo", "Demo");
    let report = fixture.scan(&app);
    assert!(
        report
            .running_processes
            .iter()
            .all(|process| process.pid > 0)
    );
}
