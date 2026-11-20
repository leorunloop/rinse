//! 允许域校验是安全底线，必须先有测试。

use std::path::Path;

use rinse_core::scope::{
    ScopeError, ensure_under_home, forbidden_roots, is_forbidden, is_sane_home, is_under_home,
    normalize_lexical,
};

const HOME: &str = "/Users/alice";

#[test]
fn normalize_resolves_dot_and_dotdot() {
    assert_eq!(
        normalize_lexical(Path::new("/Users/alice/./Library/../Downloads")),
        Path::new("/Users/alice/Downloads")
    );
    assert_eq!(
        normalize_lexical(Path::new("/Users/alice/Library/Caches/")),
        Path::new("/Users/alice/Library/Caches")
    );
    // `/..` 不能把根弹掉。
    assert_eq!(normalize_lexical(Path::new("/../etc")), Path::new("/etc"));
}

#[test]
fn accepts_path_inside_home() {
    let ok = ensure_under_home(
        Path::new(HOME),
        Path::new("/Users/alice/Library/Caches/foo"),
    )
    .expect("home 内的路径应当通过");
    assert_eq!(ok, Path::new("/Users/alice/Library/Caches/foo"));
}

#[test]
fn rejects_escape_via_parent_dir() {
    let err = ensure_under_home(Path::new(HOME), Path::new("/Users/alice/../../etc/passwd"))
        .expect_err("越界路径必须被拒绝");
    assert!(
        matches!(
            err,
            ScopeError::OutsideHome { .. } | ScopeError::Forbidden(_)
        ),
        "越界应报 OutsideHome 或 Forbidden，实际 {err:?}"
    );
}

#[test]
fn rejects_paths_outside_home() {
    for path in [
        "/Library/Caches",
        "/System/Library/Caches",
        "/Applications/Safari.app",
        "/dev/null",
        "/Users/bob/Library/Caches",
    ] {
        let err = ensure_under_home(Path::new(HOME), Path::new(path))
            .expect_err("home 之外的路径必须拒绝");
        assert!(
            matches!(
                err,
                ScopeError::OutsideHome { .. } | ScopeError::Forbidden(_)
            ),
            "{path} 应被拒绝，实际 {err:?}"
        );
    }
}

#[test]
fn allows_home_under_temporary_directory() {
    // 测试 fixture 常落在 /var/folders/...：/var 在禁止根清单里，但它是 home 的祖先，
    // 不能因此把 home 内的路径整片判死。
    let home = Path::new("/var/folders/xy/T/rinse-fixture");
    assert!(is_sane_home(home));
    let target = Path::new("/var/folders/xy/T/rinse-fixture/Library/Caches/a");
    let ok = ensure_under_home(home, target).expect("临时目录下的 home 应当可用");
    assert_eq!(ok, target);
}

#[test]
fn rejects_insane_home_roots() {
    for home in ["/", "/System", "/Library", "/private"] {
        assert!(!is_sane_home(Path::new(home)), "{home} 不该被当成合法 home");
        let target = Path::new(home).join("Library/Caches");
        let err = ensure_under_home(Path::new(home), &target).expect_err("危险 home 必须被拒绝");
        assert!(
            matches!(err, ScopeError::Forbidden(_)),
            "{home} 实际 {err:?}"
        );
    }
}

#[test]
fn rejects_relative_path() {
    let err = ensure_under_home(Path::new(HOME), Path::new("Library/Caches"))
        .expect_err("相对路径必须被拒绝");
    assert!(matches!(err, ScopeError::RelativePath(_)));
}

#[test]
fn rejects_home_root_itself() {
    let err = ensure_under_home(Path::new(HOME), Path::new(HOME)).expect_err("不允许清空整个 home");
    assert!(matches!(err, ScopeError::RootItself(_)));
}

#[test]
fn forbidden_roots_do_not_capture_home_paths() {
    // `~/Library` 是允许的；只有系统级 `/Library` 被禁止。
    assert!(!is_forbidden(Path::new("/Users/alice/Library/Caches")));
    assert!(is_forbidden(Path::new("/Library/Caches")));
    assert!(is_forbidden(Path::new("/")));
    assert!(forbidden_roots().contains(&"/System"));
    assert!(is_under_home(
        Path::new(HOME),
        Path::new("/Users/alice/.Trash")
    ));
    assert!(!is_under_home(
        Path::new(HOME),
        Path::new("/Users/bob/.Trash")
    ));
}
