//! 已安装应用枚举：只读扫描应用根目录，组装 `InstalledApp`。
//!
//! 测试与 CLI 都通过 [`AppRoots`] 注入根目录，绝不读本机真实的 `/Applications`。

use std::path::{Path, PathBuf};

use rinse_core::InstalledApp;

use crate::PlatformError;
use crate::bundles::{
    BundleSignals, HomebrewCaskIndex, bundle_bytes, bundle_info, bundle_signals,
    bundle_signals_with_cask_index, default_homebrew_roots, last_used_unix, self_bundle_path,
};

/// 应用枚举与 Homebrew 探测使用的根目录。
#[derive(Debug, Clone)]
pub struct AppRoots {
    /// 第三方应用根，例如 `/Applications`、`~/Applications`。
    pub applications: Vec<PathBuf>,
    /// 必须排除的系统应用根或自身所在目录（按前缀）。
    pub excluded_apps: Vec<PathBuf>,
    /// Homebrew Caskroom 根。
    pub homebrew: Vec<PathBuf>,
}

impl AppRoots {
    /// 生产默认值：`/Applications` + `~/Applications`，排除 `/System/Applications` 与 Rinse 自身。
    #[must_use]
    pub fn defaults(home: &Path) -> Self {
        let mut excluded_apps = vec![PathBuf::from("/System/Applications")];
        if let Some(self_app) = self_bundle_path() {
            excluded_apps.push(self_app);
        }
        Self {
            applications: vec![PathBuf::from("/Applications"), home.join("Applications")],
            excluded_apps,
            homebrew: default_homebrew_roots(),
        }
    }
}

/// 枚举第三方已安装应用；坏包与不可读目录静默跳过。
#[must_use]
pub fn list_installed_apps(roots: &AppRoots) -> Vec<InstalledApp> {
    let cask_index = HomebrewCaskIndex::from_roots(&roots.homebrew);
    let mut apps = Vec::new();
    let mut seen_paths = Vec::new();
    for root in &roots.applications {
        let Ok(entries) = std::fs::read_dir(root) else {
            continue;
        };
        for entry in entries.flatten() {
            let path = entry.path();
            if path.extension().is_none_or(|ext| ext != "app") {
                continue;
            }
            if is_excluded(&path, &roots.excluded_apps) || seen_paths.contains(&path) {
                continue;
            }
            let Ok(signals) = bundle_signals_with_cask_index(&path, &cask_index) else {
                continue;
            };
            let app = installed_app_from_signals(&path, signals);
            seen_paths.push(path);
            apps.push(app);
        }
    }
    apps.sort_by(|left, right| {
        left.name
            .to_lowercase()
            .cmp(&right.name.to_lowercase())
            .then_with(|| left.path.cmp(&right.path))
    });
    apps
}

/// 只读取已安装应用的主 Bundle ID，供厂商共享目录判定等轻量场景使用。
///
/// 刻意不计算体积、不扫子包、不读 Entitlements：调用方只需要「本机还装了谁」。
#[must_use]
pub fn list_installed_bundle_ids(roots: &AppRoots) -> Vec<String> {
    let mut ids = Vec::new();
    for root in &roots.applications {
        let Ok(entries) = std::fs::read_dir(root) else {
            continue;
        };
        for entry in entries.flatten() {
            let path = entry.path();
            if path.extension().is_none_or(|ext| ext != "app")
                || is_excluded(&path, &roots.excluded_apps)
            {
                continue;
            }
            if let Ok(info) = bundle_info(&path) {
                ids.push(info.id);
            }
        }
    }
    ids.sort();
    ids.dedup();
    ids
}

/// 只扫描一个指定 `.app`（拖入路径也走这里）。
pub fn installed_app(
    path: &Path,
    homebrew_roots: &[PathBuf],
) -> Result<InstalledApp, PlatformError> {
    installed_app_with_signals(path, homebrew_roots).map(|(app, _)| app)
}

/// 同时返回组装好的应用与原始信号；卸载扫描需要子 Bundle ID 与 App Group 做匹配。
pub fn installed_app_with_signals(
    path: &Path,
    homebrew_roots: &[PathBuf],
) -> Result<(InstalledApp, BundleSignals), PlatformError> {
    let signals = bundle_signals(path, homebrew_roots)?;
    let app = installed_app_from_signals(path, signals.clone());
    Ok((app, signals))
}

/// 把信号组装成报告里的 `InstalledApp`；体积与最近使用时间在这里补齐。
fn installed_app_from_signals(path: &Path, signals: BundleSignals) -> InstalledApp {
    InstalledApp {
        name: signals.info.name,
        bundle_id: signals.info.id,
        version: signals.info.version,
        path: path.to_path_buf(),
        bundle_bytes: bundle_bytes(path),
        source: signals.source,
        last_used_unix: last_used_unix(path),
        has_official_uninstaller: signals.has_official_uninstaller,
        has_system_extension: signals.has_system_extension,
    }
}

/// 是否位于排除根之下。
fn is_excluded(path: &Path, excluded: &[PathBuf]) -> bool {
    excluded.iter().any(|root| {
        path.starts_with(root) || std::fs::canonicalize(path).is_ok_and(|p| p.starts_with(root))
    })
}

/// 只读确认一个路径是合法 `.app`（供拖入路径前置校验）。
#[must_use]
pub fn is_app_bundle(path: &Path) -> bool {
    path.extension().is_some_and(|ext| ext == "app") && bundle_info(path).is_ok()
}
