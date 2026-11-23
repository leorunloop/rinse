//! `Info.plist` 解析：成功路径与三种失败。

use rinse_macos::{PlatformError, bundle_info};
use rinse_testkit::FixtureHome;

use crate::support::{BUNDLE_ID, PLIST_XML, make_app};

#[test]
fn bundle_info_reads_identity_name_and_version() {
    let sandbox = FixtureHome::empty();
    let app = make_app(sandbox.path(), Some(PLIST_XML));

    let info = bundle_info(&app).expect("应能解析 Info.plist");
    assert_eq!(info.id, BUNDLE_ID);
    assert_eq!(
        info.name, "演示应用",
        "CFBundleDisplayName 优先于 CFBundleName"
    );
    assert_eq!(info.version, "1.2.3", "短版本号优先");
    assert_eq!(info.path, app);
}

#[test]
fn bundle_without_plist_is_not_a_bundle() {
    let sandbox = FixtureHome::empty();
    let app = make_app(sandbox.path(), None);

    let err = bundle_info(&app).expect_err("缺 Info.plist 应报错");
    assert!(
        matches!(err, PlatformError::NotABundle { .. }),
        "实际：{err:?}"
    );
}

#[test]
fn bundle_without_identifier_is_not_a_bundle() {
    let sandbox = FixtureHome::empty();
    let plist = PLIST_XML.replace(
        "<key>CFBundleIdentifier</key><string>com.example.demo</string>",
        "",
    );
    let app = make_app(sandbox.path(), Some(&plist));

    let err = bundle_info(&app).expect_err("缺 CFBundleIdentifier 应报错");
    assert!(
        matches!(err, PlatformError::NotABundle { .. }),
        "实际：{err:?}"
    );
}

#[test]
fn broken_plist_is_reported_as_a_parse_error() {
    let sandbox = FixtureHome::empty();
    let app = make_app(sandbox.path(), Some("<plist><dict>"));

    let err = bundle_info(&app).expect_err("坏 plist 应报错");
    assert!(matches!(err, PlatformError::Plist { .. }), "实际：{err:?}");
}
