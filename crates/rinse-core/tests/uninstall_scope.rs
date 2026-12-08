//! 卸载安全域：硬红线、白名单根、自身保护与路径穿越。

use std::path::Path;

use rinse_core::scope::{UninstallScopeError, ensure_uninstall_target};

const HOME: &str = "/Users/alice";
const SELF_APP: &str = "/Applications/Rinse.app";

fn check(path: &str) -> Result<std::path::PathBuf, UninstallScopeError> {
    ensure_uninstall_target(Path::new(HOME), Path::new(path), Some(Path::new(SELF_APP)))
}

#[test]
fn hard_forbidden_roots_are_rejected() {
    for path in [
        "/",
        "/System",
        "/System/Applications",
        "/System/Applications/Safari.app",
        "/usr/local/bin/demo",
        "/bin/sh",
        "/sbin/launchd",
        "/dev/null",
        "/etc/hosts",
        "/cores",
        "/Volumes/External",
        "/private/etc/hosts",
        "/private/var/vm/sleepimage",
    ] {
        let err = check(path).expect_err("硬红线必须拒绝");
        assert!(
            matches!(err, UninstallScopeError::Forbidden(_)),
            "{path} 应报 Forbidden，实际 {err:?}"
        );
    }
}

#[test]
fn home_and_rinse_self_are_protected() {
    assert!(matches!(
        check(HOME),
        Err(UninstallScopeError::HomeItself(_))
    ));
    assert!(matches!(
        check("/Applications/Rinse.app/Contents/MacOS/Rinse"),
        Err(UninstallScopeError::Protected(_))
    ));
    assert!(matches!(
        check("/Users/alice/Library/Application Support/Rinse"),
        Err(UninstallScopeError::Protected(_))
    ));
    assert!(matches!(
        check("/Users/alice/Library/Application Support/Rinse/journals/a.json"),
        Err(UninstallScopeError::Protected(_))
    ));
}

#[test]
fn whitelist_roots_themselves_are_rejected() {
    for path in [
        "/Users/alice/Library/Application Support",
        "/Users/alice/Library/Caches",
        "/Users/alice/Library/Preferences",
        "/Users/alice/Library/Preferences/ByHost",
        "/Users/alice/Library/Group Containers",
        "/Library/Application Support",
        "/Library/LaunchDaemons",
        "/Library/LaunchAgents",
        "/Users/Shared",
        "/private/var/db/receipts",
        "/Users/alice/.config",
        "/Users/alice/.cache",
        "/Users/alice/.local/share",
    ] {
        let err = check(path).expect_err("白名单根目录本身必须拒绝");
        assert!(
            matches!(err, UninstallScopeError::RootItself(_)),
            "{path} 应报 RootItself，实际 {err:?}"
        );
    }
}

#[test]
fn legitimate_residue_descendants_are_accepted() {
    for path in [
        "/Users/alice/Library/Application Support/com.example.demo",
        "/Users/alice/Library/Caches/com.example.demo",
        "/Users/alice/Library/Preferences/com.example.demo.plist",
        "/Users/alice/Library/Preferences/ByHost/com.example.demo.abc.plist",
        "/Users/alice/Library/Containers/com.example.demo",
        "/Users/alice/Library/Group Containers/TEAMID.com.example.demo",
        "/Users/alice/Library/Saved Application State/com.example.demo.savedState",
        "/Users/alice/Library/LaunchAgents/com.example.demo.plist",
        "/Users/alice/Library/HTTPStorages/com.example.demo",
        "/Users/alice/Library/WebKit/com.example.demo",
        "/Users/alice/Library/Application Scripts/com.example.demo",
        "/Users/alice/Library/Cookies/com.example.demo.binarycookies",
        "/Users/alice/Library/SyncedPreferences/com.example.demo.plist",
        "/Users/alice/Library/PreferencePanes/Demo.prefPane",
        "/Users/alice/Library/Services/Demo.service",
        "/Users/alice/Library/QuickLook/Demo.qlgenerator",
        "/Users/alice/.config/demo",
        "/Users/alice/.cache/demo",
        "/Users/alice/.local/share/demo",
        "/Users/alice/.vscode",
        "/Library/Application Support/Demo",
        "/Library/Caches/Demo",
        "/Library/LaunchDaemons/com.example.demo.plist",
        "/Library/PrivilegedHelperTools/com.example.demo.helper",
        "/Library/SystemExtensions/com.example.demo.extension",
        "/Users/Shared/Demo",
        "/private/var/db/receipts/com.example.demo.plist",
        "/private/var/folders/aa/bbbb/C/com.example.demo",
    ] {
        check(path).unwrap_or_else(|err| panic!("{path} 应放行，实际 {err:?}"));
    }
}

#[test]
fn third_party_app_bundles_are_accepted() {
    for path in [
        "/Applications/Demo.app",
        "/Users/alice/Applications/Demo.app",
        "/Users/alice/Desktop/Demo.app",
    ] {
        assert_eq!(check(path).expect("第三方 .app 应放行"), Path::new(path));
    }
}

#[test]
fn parent_dir_escape_is_normalized_before_judging() {
    let err = check("/Users/alice/Library/Caches/../../Documents/secret")
        .expect_err("穿越后不在白名单内");
    assert!(
        matches!(err, UninstallScopeError::OutsideAllowedRoot(_)),
        "实际 {err:?}"
    );

    let err = check("/Applications/../../System/Applications/Safari.app")
        .expect_err("穿越回 /System 仍必须拦截");
    assert!(matches!(err, UninstallScopeError::Forbidden(_)));
}

#[test]
fn protected_dot_entries_and_plain_home_children_are_rejected() {
    for path in [
        "/Users/alice/.ssh",
        "/Users/alice/.gnupg",
        "/Users/alice/.aws",
        "/Users/alice/.kube",
        "/Users/alice/.docker",
        "/Users/alice/.Trash",
        "/Users/alice/Documents",
    ] {
        let err = check(path).expect_err("受保护或普通 home 子项必须拒绝");
        assert!(
            matches!(
                err,
                UninstallScopeError::Protected(_) | UninstallScopeError::OutsideAllowedRoot(_)
            ),
            "{path} 实际 {err:?}"
        );
    }
}

#[test]
fn var_temp_cache_requires_a_child_under_c() {
    for path in [
        "/private/var/folders/aa/bbbb/C",
        "/private/var/folders/T/C/com.example.demo",
        "/private/var/folders/aa/bbbb/T/C/com.example.demo",
    ] {
        assert!(
            matches!(check(path), Err(UninstallScopeError::OutsideAllowedRoot(_))),
            "{path} 不是真实 temp 结构，必须拒绝"
        );
    }
}

#[test]
fn protected_subtrees_and_library_apple_are_refused() {
    let err = check("/Library/Apple/System/Library/CoreServices/XProtect.app")
        .expect_err("/Library/Apple 必须硬拦截");
    assert!(matches!(err, UninstallScopeError::Forbidden(_)));

    for path in [
        "/Users/alice/.ssh/Evil.app",
        "/Users/alice/.Trash/Old.app",
        "/Users/alice/.gnupg/Evil.app",
    ] {
        let err = check(path).expect_err("受保护隐藏目录下的 .app 必须拒绝");
        assert!(
            matches!(err, UninstallScopeError::Protected(_)),
            "{path} 实际 {err:?}"
        );
    }
}

#[test]
fn relative_paths_are_rejected() {
    assert!(matches!(
        check("Library/Caches/Demo"),
        Err(UninstallScopeError::RelativePath(_))
    ));
}

#[test]
fn self_bundle_is_optional_but_data_dir_always_protected() {
    let target = ensure_uninstall_target(
        Path::new(HOME),
        Path::new("/Users/alice/Library/Application Support/Rinse/journals/a.json"),
        None,
    );
    assert!(matches!(target, Err(UninstallScopeError::Protected(_))));
}
