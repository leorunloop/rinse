//! 卸载与孤立残留测试共用的临时夹具。

use std::fs;
use std::path::{Path, PathBuf};

use rinse_macos::{UninstallRoots, scan_app_uninstall};

pub(crate) const APP_ID: &str = "com.example.demo";

pub(crate) struct Fixture {
    pub(crate) home: PathBuf,
    pub(crate) system: PathBuf,
    pub(crate) roots: UninstallRoots,
}

impl Fixture {
    pub(crate) fn new(name: &str) -> Self {
        let base =
            std::env::temp_dir().join(format!("rinse-uninstall-{}-{name}", std::process::id()));
        let _ = fs::remove_dir_all(&base);
        let home = base.join("home");
        let system = base.join("system");
        for path in [
            home.join("Applications"),
            home.join("Library"),
            system.join("Library"),
            system.join("Users/Shared"),
            system.join("private/var/db/receipts"),
            system.join("private/var/folders"),
            system.join("System/Applications"),
            system.join("System/Library/CoreServices"),
        ] {
            fs::create_dir_all(&path).expect("创建夹具目录");
        }
        let roots = UninstallRoots::fixture(&home, &system);
        Self {
            home,
            system,
            roots,
        }
    }

    pub(crate) fn app(&self, file_name: &str, id: &str, name: &str, executable: &str) -> PathBuf {
        make_app(
            &self.home.join("Applications"),
            file_name,
            id,
            name,
            executable,
        )
    }

    pub(crate) fn scan(&self, app: &Path) -> rinse_core::UninstallPlanReport {
        scan_app_uninstall(app, &self.home, &self.roots).expect("扫描应成功")
    }
}

pub(crate) fn plist(id: &str, name: &str, executable: &str) -> String {
    format!(
        r#"<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>{id}</string>
  <key>CFBundleDisplayName</key><string>{name}</string>
  <key>CFBundleName</key><string>{name}</string>
  <key>CFBundleExecutable</key><string>{executable}</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
</dict></plist>
"#
    )
}

pub(crate) fn make_app(
    root: &Path,
    file_name: &str,
    id: &str,
    name: &str,
    executable: &str,
) -> PathBuf {
    let app = root.join(format!("{file_name}.app"));
    fs::create_dir_all(app.join("Contents")).expect("创建 Contents");
    fs::write(app.join("Contents/Info.plist"), plist(id, name, executable)).expect("写 Info.plist");
    app
}

pub(crate) fn add_helper(app: &Path, id: &str) {
    let helper = app.join("Contents/Library/LoginItems/Helper.app");
    fs::create_dir_all(helper.join("Contents")).expect("创建 Helper");
    fs::write(
        helper.join("Contents/Info.plist"),
        plist(id, "Helper", "Helper"),
    )
    .expect("写 Helper Info.plist");
}

pub(crate) fn add_file(path: &Path) {
    fs::create_dir_all(path.parent().expect("父目录")).expect("创建父目录");
    fs::write(path, b"fixture").expect("写夹具文件");
}

pub(crate) fn add_receipt(
    fixture: &Fixture,
    id: &str,
    bom_paths: &[&str],
    install_location: Option<&Path>,
) {
    let receipts = &fixture.roots.receipts;
    let plist_path = receipts.join(format!("{id}.plist"));
    add_file(&plist_path);
    let install_location = install_location
        .map(|path| path.display().to_string())
        .unwrap_or_else(|| "/".to_owned());
    let plist = format!(
        r#"<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>PackageIdentifier</key><string>{id}</string>
  <key>PackageVersion</key><string>1.0</string>
  <key>InstallLocation</key><string>{install_location}</string>
</dict></plist>
"#
    );
    fs::write(&plist_path, plist).expect("写回执 plist");
    let mut bom = Vec::new();
    for path in bom_paths {
        bom.extend_from_slice(path.as_bytes());
        bom.push(0);
    }
    fs::write(receipts.join(format!("{id}.bom")), bom).expect("写 BOM");
}
