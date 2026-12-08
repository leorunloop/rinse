//! 卸载用例的安全域入口：系统应用、Rinse 自身与相对路径必须在平台扫描之前被拒绝。

use std::path::Path;

use rinse_engine::{EngineError, scan_app_uninstall};

#[test]
fn system_apps_are_refused_before_scanning() {
    let home = std::env::temp_dir().join(format!("rinse-engine-uninstall-{}", std::process::id()));
    let result = scan_app_uninstall(Path::new("/System/Applications/Safari.app"), &home);
    assert!(
        matches!(result, Err(EngineError::UninstallScope(_))),
        "系统应用必须在卸载入口被拒绝：{result:?}"
    );
}

#[test]
fn relative_app_paths_are_refused() {
    let home = std::env::temp_dir().join(format!("rinse-engine-uninstall-{}", std::process::id()));
    let result = scan_app_uninstall(Path::new("Applications/Demo.app"), &home);
    assert!(matches!(result, Err(EngineError::RelativePath(_))));
}
