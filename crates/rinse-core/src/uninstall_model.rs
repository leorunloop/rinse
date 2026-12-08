//! 软件卸载的只读领域模型（阶段 1）。
//!
//! 这里只描述「发现了什么」，不描述「怎么删」。字段与 `006` 设计文档的 JSON 契约一一对应，
//! 键名统一 `snake_case`；加字段不升 `SCHEMA_VERSION`（沿用 `2`），删改字段才升。

use std::path::{Path, PathBuf};

use serde::{Deserialize, Serialize};

use crate::model::SCHEMA_VERSION;

/// 应用的安装来源。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum AppSource {
    /// 用户直接安装（拖入 `/Applications` 或 `~/Applications`）。
    Direct,
    /// App Store 安装（`Contents/_MASReceipt/receipt` 存在）。
    AppStore,
    /// Homebrew Cask 安装，附带 Cask 名称。
    HomebrewCask {
        /// Caskroom 里的 cask 名，例如 `visual-studio-code`。
        cask_name: String,
    },
}

/// 残留与应用的关联强度。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum MatchConfidence {
    /// 强关联：主/子 Bundle ID、Entitlements、pkg BOM、应用本体。
    Exact,
    /// 弱关联：名称启发式、厂商共享目录、dotfile。
    Heuristic,
}

/// 卸载残留的位置类别。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum UninstallCategory {
    /// 应用包本体。
    AppBundle,
    /// `~/Library/Application Support`。
    ApplicationSupport,
    /// `~/Library/Caches`。
    Caches,
    /// `~/Library/Preferences`。
    Preferences,
    /// `~/Library/Preferences/ByHost`。
    PreferencesByHost,
    /// `~/Library/Containers`。
    Containers,
    /// `~/Library/Group Containers`。
    GroupContainers,
    /// `~/Library/Saved Application State`。
    SavedState,
    /// `~/Library/Logs`。
    Logs,
    /// `~/Library/LaunchAgents`。
    LaunchAgent,
    /// `~/Library/HTTPStorages`。
    HttpStorages,
    /// `~/Library/WebKit`。
    WebKit,
    /// `~/Library/Application Scripts`。
    ApplicationScripts,
    /// `~/Library/Cookies`。
    Cookies,
    /// `~/Library/SyncedPreferences`。
    SyncedPreferences,
    /// `~/Library/PreferencePanes`。
    PreferencePanes,
    /// `~/Library/Services`。
    Services,
    /// `~/Library/QuickLook`。
    QuickLook,
    /// `~/.config`、`~/.cache`、`~/.local/share` 等 UNIX 配置目录。
    UnixDotConfig,
    /// `/private/var/folders/*/*/C` 下的临时缓存。
    VarTempCache,
    /// `/Library/Application Support`。
    SystemApplicationSupport,
    /// `/Library/Caches`。
    SystemCaches,
    /// `/Library/Preferences`。
    SystemPreferences,
    /// `/Library/LaunchAgents`。
    SystemLaunchAgent,
    /// `/Library/LaunchDaemons`。
    SystemLaunchDaemon,
    /// `/Library/PrivilegedHelperTools`。
    PrivilegedHelperTools,
    /// `/Library/Logs`。
    SystemLogs,
    /// `/Library/PreferencePanes`。
    SystemPreferencePanes,
    /// `/Library/SystemExtensions`。
    SystemExtensions,
    /// `/Users/Shared`。
    UsersShared,
    /// `/private/var/db/receipts`。
    PkgReceipts,
}

impl UninstallCategory {
    /// 是否属于系统域（`/Library`、`/Users/Shared`、receipts）。
    #[must_use]
    pub fn is_system(self) -> bool {
        matches!(
            self,
            Self::SystemApplicationSupport
                | Self::SystemCaches
                | Self::SystemPreferences
                | Self::SystemLaunchAgent
                | Self::SystemLaunchDaemon
                | Self::PrivilegedHelperTools
                | Self::SystemLogs
                | Self::SystemPreferencePanes
                | Self::SystemExtensions
                | Self::UsersShared
                | Self::PkgReceipts
        )
    }

    /// 排序用的稳定序号；声明顺序即展示顺序。
    #[must_use]
    pub fn order(self) -> u8 {
        match self {
            Self::AppBundle => 0,
            Self::ApplicationSupport => 1,
            Self::Caches => 2,
            Self::Preferences => 3,
            Self::PreferencesByHost => 4,
            Self::Containers => 5,
            Self::GroupContainers => 6,
            Self::SavedState => 7,
            Self::Logs => 8,
            Self::LaunchAgent => 9,
            Self::HttpStorages => 10,
            Self::WebKit => 11,
            Self::ApplicationScripts => 12,
            Self::Cookies => 13,
            Self::SyncedPreferences => 14,
            Self::PreferencePanes => 15,
            Self::Services => 16,
            Self::QuickLook => 17,
            Self::UnixDotConfig => 18,
            Self::VarTempCache => 19,
            Self::SystemApplicationSupport => 20,
            Self::SystemCaches => 21,
            Self::SystemPreferences => 22,
            Self::SystemLaunchAgent => 23,
            Self::SystemLaunchDaemon => 24,
            Self::PrivilegedHelperTools => 25,
            Self::SystemLogs => 26,
            Self::SystemPreferencePanes => 27,
            Self::SystemExtensions => 28,
            Self::UsersShared => 29,
            Self::PkgReceipts => 30,
        }
    }
}

/// 一个已安装的第三方应用。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct InstalledApp {
    /// 展示名。
    pub name: String,
    /// 主包 `CFBundleIdentifier`。
    pub bundle_id: String,
    /// 版本（`CFBundleShortVersionString` > `CFBundleVersion`）；读不到时为空串。
    pub version: String,
    /// `.app` 的绝对路径。
    pub path: PathBuf,
    /// `.app` 本体的字节数。
    pub bundle_bytes: u64,
    /// 安装来源。
    pub source: AppSource,
    /// 最近访问时间（Unix 秒）；文件系统不提供时为空。
    pub last_used_unix: Option<u64>,
    /// 包内是否存在 `Uninstall*.app`。
    pub has_official_uninstaller: bool,
    /// 包内是否存在系统扩展。
    pub has_system_extension: bool,
}

/// 正在运行的应用进程。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct RunningAppProcess {
    /// 进程号。
    pub pid: u32,
    /// 进程名（通常是可执行文件名）。
    pub name: String,
    /// 归属的主/子 Bundle ID；识别不到时为空。
    pub bundle_id: Option<String>,
    /// 可执行文件的绝对路径。
    pub executable_path: PathBuf,
}

/// 一条卸载残留。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct UninstallItem {
    /// 稳定哈希 ID（同一路径跨次扫描保持不变）。
    pub id: String,
    /// 绝对路径。
    pub path: PathBuf,
    /// 位置类别。
    pub category: UninstallCategory,
    /// 字节数；目录用快遍历累计。
    pub bytes: u64,
    /// 关联强度。
    pub confidence: MatchConfidence,
    /// 命中依据（给人看）。
    pub match_reason: String,
    /// 是否需要管理员权限才能移出。
    pub requires_admin: bool,
    /// 是否默认勾选（只有强关联为 `true`）。
    pub default_checked: bool,
}

/// 单个应用的彻底卸载计划（只读发现）。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct UninstallPlanReport {
    /// 恒为 [`crate::SCHEMA_VERSION`]。
    pub schema_version: u32,
    /// 被扫描的应用。
    pub app: InstalledApp,
    /// 扫描时正在运行的匹配进程。
    pub running_processes: Vec<RunningAppProcess>,
    /// 发现的残留条目。
    pub items: Vec<UninstallItem>,
    /// 匹配到的 `.pkg` 回执 ID。
    pub pkg_receipt_ids: Vec<String>,
    /// 给人看的说明（权限、降级等）。
    pub notes: Vec<String>,
}

impl UninstallPlanReport {
    /// 用当前 schema 组装一份计划；条目与回执由平台层填充。
    #[must_use]
    pub fn new(
        app: InstalledApp,
        running_processes: Vec<RunningAppProcess>,
        items: Vec<UninstallItem>,
        pkg_receipt_ids: Vec<String>,
        notes: Vec<String>,
    ) -> Self {
        Self {
            schema_version: SCHEMA_VERSION,
            app,
            running_processes,
            items,
            pkg_receipt_ids,
            notes,
        }
    }
}

/// 一组推测属于同一个原应用的孤立残留。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct OrphanGroup {
    /// 稳定哈希 ID。
    pub id: String,
    /// 推测的应用名或反向域名。
    pub inferred_name: String,
    /// 推测的 Bundle ID；无法推断时为空。
    pub inferred_bundle_id: Option<String>,
    /// 组内条目字节合计。
    pub total_bytes: u64,
    /// 组内最新修改距今天数；读不到时间时为空。
    pub age_days: Option<u64>,
    /// 组内条目；全部 `default_checked = false`。
    pub items: Vec<UninstallItem>,
}

impl OrphanGroup {
    /// 组装一组孤立残留，并强制所有条目默认不勾选。
    #[must_use]
    pub fn new(
        inferred_name: String,
        inferred_bundle_id: Option<String>,
        age_days: Option<u64>,
        mut items: Vec<UninstallItem>,
    ) -> Self {
        for item in &mut items {
            item.default_checked = false;
        }
        let total_bytes = items
            .iter()
            .fold(0_u64, |sum, item| sum.saturating_add(item.bytes));
        let group_key = inferred_bundle_id.as_deref().unwrap_or(&inferred_name);
        Self {
            id: stable_id("orphan", group_key),
            inferred_name,
            inferred_bundle_id,
            total_bytes,
            age_days,
            items,
        }
    }
}

/// 孤立残留扫描报告。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct OrphanScanReport {
    /// 恒为 [`crate::SCHEMA_VERSION`]。
    pub schema_version: u32,
    /// 扫描时间（Unix 秒）。
    pub scanned_at_unix: u64,
    /// 按推测原应用分组的残留。
    pub groups: Vec<OrphanGroup>,
    /// 给人看的说明。
    pub notes: Vec<String>,
}

/// 同一路径的稳定短 ID：FNV-1a 64 位，跨进程/跨次扫描一致。
#[must_use]
pub fn stable_id(prefix: &str, key: &str) -> String {
    let mut hash: u64 = 0xcbf2_9ce4_8422_2325;
    for byte in key.as_bytes() {
        hash ^= u64::from(*byte);
        hash = hash.wrapping_mul(0x0000_0100_0000_01b3);
    }
    format!("{prefix}-{hash:016x}")
}

/// 路径的稳定短 ID；路径以显示形式参与哈希，便于在报告里对照。
#[must_use]
pub fn stable_path_id(prefix: &str, path: &Path) -> String {
    stable_id(prefix, &path.to_string_lossy())
}
