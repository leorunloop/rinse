//! 运行中进程与卸载应用的纯过滤逻辑：包内路径、主/子 Bundle ID、特权 Helper 路径。

use std::path::Path;

use rinse_core::RunningAppProcess;

/// 进程是否属于这个应用：包内路径、主/子 Bundle ID、或独立特权 Helper 的可执行名。
#[must_use]
pub(crate) fn process_matches(
    process: &RunningAppProcess,
    app_path: &Path,
    main_id: &str,
    child_ids: &[String],
) -> bool {
    if process.executable_path.starts_with(app_path) {
        return true;
    }

    let bundle_matches = process.bundle_id.as_ref().is_some_and(|id| {
        id == main_id
            || id.starts_with(&format!("{main_id}."))
            || child_ids.iter().any(|child| child == id)
    });
    if bundle_matches {
        return true;
    }

    let executable_name = process
        .executable_path
        .file_name()
        .and_then(|name| name.to_str())
        .unwrap_or_default();
    let name_matches = executable_name == main_id
        || executable_name.starts_with(&format!("{main_id}."))
        || child_ids.iter().any(|child| child == executable_name);
    if name_matches {
        return true;
    }

    process
        .executable_path
        .starts_with("/Library/PrivilegedHelperTools")
        && process.executable_path.iter().any(|component| {
            let component = component.to_string_lossy();
            component == main_id
                || component.starts_with(&format!("{main_id}."))
                || child_ids.iter().any(|child| component == *child)
        })
}

#[cfg(test)]
mod process_tests {
    use std::path::PathBuf;

    use super::*;

    fn process(path: &str, bundle_id: Option<&str>) -> RunningAppProcess {
        RunningAppProcess {
            pid: 42,
            name: "Demo".to_owned(),
            bundle_id: bundle_id.map(ToOwned::to_owned),
            executable_path: PathBuf::from(path),
        }
    }

    #[test]
    fn privileged_helper_is_matched_by_executable_name_or_parent() {
        let app = Path::new("/Applications/Demo.app");
        let children = vec!["com.example.demo.helper".to_owned()];

        let helper = process(
            "/Library/PrivilegedHelperTools/com.example.demo.helper",
            None,
        );
        assert!(process_matches(&helper, app, "com.example.demo", &children));

        let nested = process(
            "/Library/PrivilegedHelperTools/com.example.demo.helper/run",
            None,
        );
        assert!(process_matches(&nested, app, "com.example.demo", &children));
    }

    #[test]
    fn app_path_and_bundle_ids_are_matched_without_privileged_paths() {
        let app = Path::new("/Applications/Demo.app");
        let children = vec!["com.example.demo.helper".to_owned()];

        assert!(process_matches(
            &process(
                "/Applications/Demo.app/Contents/MacOS/Demo",
                Some("com.example.demo")
            ),
            app,
            "com.example.demo",
            &children
        ));
        assert!(process_matches(
            &process("/private/var/run/helper", Some("com.example.demo.helper")),
            app,
            "com.example.demo",
            &children
        ));
    }

    #[test]
    fn unrelated_processes_are_ignored() {
        let app = Path::new("/Applications/Demo.app");
        let children = vec!["com.example.demo.helper".to_owned()];
        let unrelated = process("/usr/sbin/launchd", None);

        assert!(!process_matches(
            &unrelated,
            app,
            "com.example.demo",
            &children
        ));
    }
}
