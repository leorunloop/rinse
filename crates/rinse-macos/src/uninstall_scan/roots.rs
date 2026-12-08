//! 卸载扫描的根目录矩阵；生产默认值与测试注入共用同一份结构。

use std::path::{Path, PathBuf};

use rinse_core::UninstallCategory;

use crate::apps::AppRoots;
use crate::bundles::default_homebrew_roots;

/// 一个类别对应的扫描根。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct CategoryRoot {
    /// 残留类别。
    pub category: UninstallCategory,
    /// 目录绝对路径。
    pub path: PathBuf,
}

/// 卸载扫描与孤立扫描使用的根目录集合。
#[derive(Debug, Clone)]
pub struct UninstallRoots {
    /// 当前用户 home。
    pub home: PathBuf,
    /// `~/Library`（测试可注入临时目录）。
    pub user_library: PathBuf,
    /// `/Library`（测试可注入）。
    pub system_library: PathBuf,
    /// `/Users/Shared`（测试可注入）。
    pub users_shared: PathBuf,
    /// `/private/var/db/receipts`（测试可注入）。
    pub receipts: PathBuf,
    /// `/private/var/folders`（测试可注入）。
    pub var_folders: PathBuf,
    /// 第三方应用枚举根。
    pub app_roots: AppRoots,
    /// 活跃指纹库使用的系统应用根。
    pub system_app_roots: Vec<PathBuf>,
    /// 活跃指纹库使用的 CoreServices 根。
    pub core_services: Vec<PathBuf>,
}

impl UninstallRoots {
    /// 生产默认值。
    #[must_use]
    pub fn defaults(home: &Path) -> Self {
        Self {
            home: home.to_path_buf(),
            user_library: home.join("Library"),
            system_library: PathBuf::from("/Library"),
            users_shared: PathBuf::from("/Users/Shared"),
            receipts: PathBuf::from("/private/var/db/receipts"),
            var_folders: PathBuf::from("/private/var/folders"),
            app_roots: AppRoots::defaults(home),
            system_app_roots: vec![PathBuf::from("/System/Applications")],
            core_services: vec![PathBuf::from("/System/Library/CoreServices")],
        }
    }

    /// 测试用夹具：全部系统目录也落在临时目录里。
    #[must_use]
    pub fn fixture(home: &Path, system_root: &Path) -> Self {
        Self {
            home: home.to_path_buf(),
            user_library: home.join("Library"),
            system_library: system_root.join("Library"),
            users_shared: system_root.join("Users/Shared"),
            receipts: system_root.join("private/var/db/receipts"),
            var_folders: system_root.join("private/var/folders"),
            app_roots: AppRoots {
                applications: vec![home.join("Applications")],
                excluded_apps: Vec::new(),
                homebrew: default_homebrew_roots(),
            },
            system_app_roots: vec![system_root.join("System/Applications")],
            core_services: vec![system_root.join("System/Library/CoreServices")],
        }
    }

    /// 用户域扫描根（不含 dot 目录与临时缓存）。
    #[must_use]
    pub fn user_roots(&self) -> Vec<CategoryRoot> {
        let library = &self.user_library;
        vec![
            root(
                UninstallCategory::ApplicationSupport,
                library.join("Application Support"),
            ),
            root(UninstallCategory::Caches, library.join("Caches")),
            root(UninstallCategory::Preferences, library.join("Preferences")),
            root(
                UninstallCategory::PreferencesByHost,
                library.join("Preferences/ByHost"),
            ),
            root(UninstallCategory::Containers, library.join("Containers")),
            root(
                UninstallCategory::GroupContainers,
                library.join("Group Containers"),
            ),
            root(
                UninstallCategory::SavedState,
                library.join("Saved Application State"),
            ),
            root(UninstallCategory::Logs, library.join("Logs")),
            root(UninstallCategory::LaunchAgent, library.join("LaunchAgents")),
            root(
                UninstallCategory::HttpStorages,
                library.join("HTTPStorages"),
            ),
            root(UninstallCategory::WebKit, library.join("WebKit")),
            root(
                UninstallCategory::ApplicationScripts,
                library.join("Application Scripts"),
            ),
            root(UninstallCategory::Cookies, library.join("Cookies")),
            root(
                UninstallCategory::SyncedPreferences,
                library.join("SyncedPreferences"),
            ),
            root(
                UninstallCategory::PreferencePanes,
                library.join("PreferencePanes"),
            ),
            root(UninstallCategory::Services, library.join("Services")),
            root(UninstallCategory::QuickLook, library.join("QuickLook")),
        ]
    }

    /// `$HOME` 下的 UNIX dot 目录。
    #[must_use]
    pub fn dot_roots(&self) -> Vec<CategoryRoot> {
        vec![
            root(UninstallCategory::UnixDotConfig, self.home.join(".config")),
            root(UninstallCategory::UnixDotConfig, self.home.join(".cache")),
            root(
                UninstallCategory::UnixDotConfig,
                self.home.join(".local/share"),
            ),
        ]
    }

    /// 系统域扫描根。
    #[must_use]
    pub fn system_roots(&self) -> Vec<CategoryRoot> {
        let library = &self.system_library;
        vec![
            root(
                UninstallCategory::SystemApplicationSupport,
                library.join("Application Support"),
            ),
            root(UninstallCategory::SystemCaches, library.join("Caches")),
            root(
                UninstallCategory::SystemPreferences,
                library.join("Preferences"),
            ),
            root(
                UninstallCategory::SystemLaunchAgent,
                library.join("LaunchAgents"),
            ),
            root(
                UninstallCategory::SystemLaunchDaemon,
                library.join("LaunchDaemons"),
            ),
            root(
                UninstallCategory::PrivilegedHelperTools,
                library.join("PrivilegedHelperTools"),
            ),
            root(UninstallCategory::SystemLogs, library.join("Logs")),
            root(
                UninstallCategory::SystemPreferencePanes,
                library.join("PreferencePanes"),
            ),
            root(
                UninstallCategory::SystemExtensions,
                library.join("SystemExtensions"),
            ),
            root(UninstallCategory::UsersShared, self.users_shared.clone()),
        ]
    }

    /// 由路径反推类别（用于 `.pkg` BOM 路径与孤立扫描）。
    #[must_use]
    pub fn category_for_path(&self, path: &Path) -> Option<UninstallCategory> {
        self.user_roots()
            .into_iter()
            .chain(self.dot_roots())
            .chain(self.system_roots())
            .find(|candidate| path != candidate.path && path.starts_with(&candidate.path))
            .map(|candidate| candidate.category)
    }

    /// 路径是否恰好等于某个白名单根目录本身。
    #[must_use]
    pub fn is_whitelist_root(&self, path: &Path) -> bool {
        self.user_roots()
            .into_iter()
            .chain(self.dot_roots())
            .chain(self.system_roots())
            .any(|candidate| candidate.path == path)
            || path == self.receipts
    }
}

fn root(category: UninstallCategory, path: PathBuf) -> CategoryRoot {
    CategoryRoot { category, path }
}
