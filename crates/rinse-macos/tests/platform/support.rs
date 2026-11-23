//! 各模块共用的夹具。

use std::fs;
use std::path::{Path, PathBuf};

use rinse_core::{WalkOptions, WalkSummary, Walker};

/// 测试里统一使用的 bundle id。
pub(crate) const BUNDLE_ID: &str = "com.example.demo";

/// 一份字段齐全的 `Info.plist`，bundle id 是 [`BUNDLE_ID`]。
pub(crate) const PLIST_XML: &str = r#"<?xml version="1.0" encoding="UTF-8"?>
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

/// 在 `parent` 下造一个 `Demo.app`；`plist` 为 `None` 时不写 `Info.plist`。
pub(crate) fn make_app(parent: &Path, plist: Option<&str>) -> PathBuf {
    let app = parent.join("Demo.app");
    fs::create_dir_all(app.join("Contents")).expect("创建 Contents 目录");
    if let Some(plist) = plist {
        fs::write(app.join("Contents/Info.plist"), plist).expect("写 Info.plist");
    }
    app
}

/// 遍历必须成功。
pub(crate) fn walk(walker: &dyn Walker, root: &Path, opts: &WalkOptions) -> WalkSummary {
    walker.walk(root, opts).expect("遍历不应失败")
}
