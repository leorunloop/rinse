//! 应用包元数据：读取 `.app/Contents/Info.plist`。
//!
//! 只读取指定 `.app` 的 plist，不遍历应用包内部，也不读取任何其他文件。

use std::collections::HashMap;
use std::ffi::OsString;
use std::path::{Path, PathBuf};

use plist::Value;
use rinse_core::AppSource;

use crate::PlatformError;

/// 一个应用包的元数据。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct BundleInfo {
    /// `CFBundleIdentifier`，卸载残留匹配的唯一依据。
    pub id: String,
    /// 展示名：`CFBundleDisplayName` > `CFBundleName` > `.app` 文件名。
    pub name: String,
    /// 版本：`CFBundleShortVersionString` > `CFBundleVersion`，都没有时为空串。
    pub version: String,
    /// 传入的 `.app` 路径（原样返回，便于报告里指回应用本体）。
    pub path: PathBuf,
}

/// 读取并校验一个 `.app` 包。
///
/// 失败情形：
/// - 缺 `Contents/Info.plist` → [`PlatformError::NotABundle`]；
/// - plist 存在但无法解析 → [`PlatformError::Plist`]；
/// - plist 不是字典或没有非空的 `CFBundleIdentifier` → [`PlatformError::NotABundle`]
///   （没有 id 就无法做精确残留匹配，宁可报错也不猜）。
pub fn bundle_info(app: &Path) -> Result<BundleInfo, PlatformError> {
    let plist_path = app.join("Contents").join("Info.plist");
    if !plist_path.is_file() {
        return Err(PlatformError::NotABundle {
            path: app.to_path_buf(),
        });
    }

    let value = Value::from_file(&plist_path).map_err(|source| PlatformError::Plist {
        path: plist_path.clone(),
        source,
    })?;
    let Some(dictionary) = value.as_dictionary() else {
        return Err(PlatformError::NotABundle {
            path: app.to_path_buf(),
        });
    };

    let Some(id) = first_non_empty(dictionary, &["CFBundleIdentifier"]) else {
        return Err(PlatformError::NotABundle {
            path: app.to_path_buf(),
        });
    };
    let name = first_non_empty(dictionary, &["CFBundleDisplayName", "CFBundleName"])
        .unwrap_or_else(|| {
            app.file_stem()
                .map(|stem| stem.to_string_lossy().into_owned())
                .unwrap_or_else(|| id.clone())
        });
    let version = first_non_empty(
        dictionary,
        &["CFBundleShortVersionString", "CFBundleVersion"],
    )
    .unwrap_or_default();

    Ok(BundleInfo {
        id,
        name,
        version,
        path: app.to_path_buf(),
    })
}

/// 按优先级取第一个非空字符串。
fn first_non_empty(dictionary: &plist::Dictionary, keys: &[&str]) -> Option<String> {
    keys.iter()
        .filter_map(|key| dictionary.get(key).and_then(Value::as_string))
        .map(str::trim)
        .find(|value| !value.is_empty())
        .map(ToOwned::to_owned)
}

/// 一个应用包的多信号指纹。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct BundleSignals {
    /// `Info.plist` 里的主包信息。
    pub info: BundleInfo,
    /// `CFBundleExecutable`；读不到时为空串。
    pub executable: String,
    /// 包内 Helper / XPC / PlugIn / Framework 的子 Bundle ID（不含主 ID）。
    pub child_bundle_ids: Vec<String>,
    /// 代码签名声明的 App Group（读不到时为空）。
    pub app_groups: Vec<String>,
    /// 安装来源。
    pub source: AppSource,
    /// 包内是否存在 `Uninstall*.app`。
    pub has_official_uninstaller: bool,
    /// 包内是否存在系统扩展。
    pub has_system_extension: bool,
}

/// 读取一个 `.app` 的全部信号；任何增强信号失败都只退化为空，不影响主包解析。
pub fn bundle_signals(
    app: &Path,
    homebrew_roots: &[PathBuf],
) -> Result<BundleSignals, PlatformError> {
    let cask_index = HomebrewCaskIndex::from_roots(homebrew_roots);
    bundle_signals_with_cask_index(app, &cask_index)
}

/// 复用预建的 [`HomebrewCaskIndex`] 读取应用信号，避免批量枚举时重复遍历 Caskroom。
pub fn bundle_signals_with_cask_index(
    app: &Path,
    cask_index: &HomebrewCaskIndex,
) -> Result<BundleSignals, PlatformError> {
    let info = bundle_info(app)?;
    let dictionary = plist_dictionary(app)?;
    let executable = dictionary
        .get("CFBundleExecutable")
        .and_then(Value::as_string)
        .map(str::trim)
        .filter(|value| !value.is_empty())
        .unwrap_or_default()
        .to_owned();

    let child_bundle_ids = collect_child_bundle_ids(app, &info.id);
    let app_groups = crate::entitlements::application_groups(app);
    let source = detect_source(app, cask_index);
    let has_official_uninstaller = find_uninstaller_app(app).is_some();
    let has_system_extension = app
        .join("Contents/Library/SystemExtensions")
        .read_dir()
        .is_ok_and(|mut entries| entries.next().is_some());

    Ok(BundleSignals {
        info,
        executable,
        child_bundle_ids,
        app_groups,
        source,
        has_official_uninstaller,
        has_system_extension,
    })
}

/// 读取 `Contents/Info.plist` 的字典。
fn plist_dictionary(app: &Path) -> Result<plist::Dictionary, PlatformError> {
    let plist_path = app.join("Contents/Info.plist");
    let value = Value::from_file(&plist_path).map_err(|source| PlatformError::Plist {
        path: plist_path,
        source,
    })?;
    value
        .into_dictionary()
        .ok_or_else(|| PlatformError::NotABundle {
            path: app.to_path_buf(),
        })
}

/// 枚举包内可执行子组件（`LoginItems` / `XPCServices` / `Helpers` / `PlugIns` / `Frameworks`）。
fn collect_child_bundle_ids(app: &Path, main_id: &str) -> Vec<String> {
    const SUBDIRS: [&str; 5] = [
        "LoginItems",
        "XPCServices",
        "Helpers",
        "PlugIns",
        "Frameworks",
    ];
    let mut ids = Vec::new();
    for subdir in SUBDIRS {
        let root = app.join("Contents").join("Library").join(subdir);
        collect_bundle_ids_under(&root, main_id, &mut ids);
        let root = app.join("Contents").join(subdir);
        collect_bundle_ids_under(&root, main_id, &mut ids);
    }
    ids.sort();
    ids.dedup();
    ids
}

/// 递归扫描目录下的 `.app` / `.xpc` / `.framework` 包。
fn collect_bundle_ids_under(root: &Path, main_id: &str, ids: &mut Vec<String>) {
    if !root.is_dir() {
        return;
    }
    for entry in walkdir::WalkDir::new(root)
        .max_depth(4)
        .into_iter()
        .filter_map(Result::ok)
    {
        if !entry.file_type().is_dir() {
            continue;
        }
        let path = entry.path();
        let Some(extension) = path.extension().and_then(|ext| ext.to_str()) else {
            continue;
        };
        if !matches!(extension, "app" | "appex" | "xpc" | "framework") {
            continue;
        }
        if let Some(id) = child_bundle_id(path)
            && id != main_id
            && !ids.contains(&id)
        {
            ids.push(id);
        }
    }
}

/// 读取子包 `Info.plist` 的 `CFBundleIdentifier`。
fn child_bundle_id(bundle: &Path) -> Option<String> {
    let candidates = [
        bundle.join("Contents/Info.plist"),
        bundle.join("Resources/Info.plist"),
        bundle.join("Versions/A/Resources/Info.plist"),
        bundle.join("Versions/Current/Resources/Info.plist"),
    ];
    for plist in candidates {
        if let Ok(value) = Value::from_file(&plist)
            && let Some(dictionary) = value.as_dictionary()
            && let Some(id) = dictionary
                .get("CFBundleIdentifier")
                .and_then(Value::as_string)
                .map(str::trim)
                .filter(|id| !id.is_empty())
        {
            return Some(id.to_owned());
        }
    }
    None
}

/// 包内是否存在名字以 `Uninstall` 开头的 `.app`。
fn find_uninstaller_app(app: &Path) -> Option<PathBuf> {
    walkdir::WalkDir::new(app.join("Contents"))
        .max_depth(6)
        .into_iter()
        .filter_map(Result::ok)
        .find(|entry| {
            entry.file_type().is_dir()
                && entry.path().extension().is_some_and(|ext| ext == "app")
                && entry
                    .path()
                    .file_stem()
                    .and_then(|stem| stem.to_str())
                    .is_some_and(|stem| stem.to_ascii_lowercase().starts_with("uninstall"))
        })
        .map(|entry| entry.into_path())
}

/// 预建的 Homebrew Caskroom 索引：批量枚举应用时只扫一次 Caskroom，单次查询 O(1)。
#[derive(Debug, Default, Clone)]
pub struct HomebrewCaskIndex {
    /// symlink 目标规范路径 → cask 名。
    symlink_targets: HashMap<PathBuf, String>,
    /// Caskroom 内的 `.app` 文件名 → cask 名。
    app_names: HashMap<OsString, String>,
    /// 规范化 cask 名（含 `.metadata` 或版本目录）→ 原始 cask 名。
    norm_casks: HashMap<String, String>,
}

impl HomebrewCaskIndex {
    /// 扫描给定的 Caskroom 根并建立一次性查找索引。
    #[must_use]
    pub fn from_roots(roots: &[PathBuf]) -> Self {
        let mut index = Self::default();
        for root in roots {
            let Ok(casks) = std::fs::read_dir(root) else {
                continue;
            };
            let mut cask_entries: Vec<_> = casks.flatten().collect();
            cask_entries.sort_by_key(std::fs::DirEntry::file_name);
            for cask in cask_entries {
                index.record_cask(&cask.path(), &cask.file_name().to_string_lossy());
            }
        }
        index
    }

    /// 查询一个 `.app` 对应的 Homebrew Cask 名（同时支持 symlink 与现代直接移动安装）。
    #[must_use]
    pub fn lookup(&self, app: &Path) -> Option<String> {
        let is_symlink = std::fs::symlink_metadata(app)
            .ok()
            .is_some_and(|meta| meta.file_type().is_symlink());
        if is_symlink
            && let Ok(target) = std::fs::canonicalize(app)
            && let Some(cask) = self.symlink_targets.get(&target)
        {
            return Some(cask.clone());
        }

        if let Some(stem) = app.file_stem().and_then(|s| s.to_str()) {
            let norm = normalize_cask_name(stem);
            if let Some(cask) = self.norm_casks.get(&norm) {
                return Some(cask.clone());
            }
        }

        let app_name = app.file_name()?;
        self.app_names.get(app_name).cloned()
    }

    fn record_cask(&mut self, cask_path: &Path, cask_name: &str) {
        if cask_path.join(".metadata").exists() || has_version_directory(cask_path) {
            self.norm_casks
                .entry(normalize_cask_name(cask_name))
                .or_insert_with(|| cask_name.to_owned());
        }
        for entry in walkdir::WalkDir::new(cask_path)
            .max_depth(3)
            .into_iter()
            .filter_map(Result::ok)
        {
            if !entry.file_type().is_dir() {
                continue;
            }
            let path = entry.path();
            if path.extension().is_none_or(|ext| ext != "app") {
                continue;
            }
            if let Some(file_name) = path.file_name() {
                self.app_names
                    .entry(file_name.to_os_string())
                    .or_insert_with(|| cask_name.to_owned());
            }
            if let Ok(canonical) = std::fs::canonicalize(path) {
                self.symlink_targets
                    .entry(canonical)
                    .or_insert_with(|| cask_name.to_owned());
            }
        }
    }
}

/// 识别 App Store / Homebrew Cask / 直接安装。
fn detect_source(app: &Path, cask_index: &HomebrewCaskIndex) -> AppSource {
    if app.join("Contents/_MASReceipt/receipt").is_file() {
        return AppSource::AppStore;
    }
    if let Some(cask_name) = cask_index.lookup(app) {
        return AppSource::HomebrewCask { cask_name };
    }
    AppSource::Direct
}

/// Caskroom 的 `<cask>/<version>/` 目录（忽略 `.metadata` 这类隐藏项）。
fn has_version_directory(cask: &Path) -> bool {
    let Ok(children) = std::fs::read_dir(cask) else {
        return false;
    };
    children
        .flatten()
        .any(|child| child.path().is_dir() && !child.file_name().to_string_lossy().starts_with('.'))
}

/// cask 名与应用名的宽松比较：只保留字母数字并小写。
fn normalize_cask_name(name: &str) -> String {
    name.chars()
        .filter(|ch| ch.is_alphanumeric())
        .flat_map(|ch| ch.to_lowercase())
        .collect()
}

/// 默认的 Homebrew Caskroom 根。
#[must_use]
pub fn default_homebrew_roots() -> Vec<PathBuf> {
    vec![
        PathBuf::from("/opt/homebrew/Caskroom"),
        PathBuf::from("/usr/local/Caskroom"),
    ]
}

/// 当前进程所属的 `.app`；CLI / 测试二进制不在 `.app` 内时为空。
#[must_use]
pub fn self_bundle_path() -> Option<PathBuf> {
    std::env::current_exe()
        .ok()?
        .ancestors()
        .find(|path| path.extension().is_some_and(|ext| ext == "app"))
        .map(Path::to_path_buf)
}

/// `.app` 本体的字节数；读不到时按 0 返回（与扫描页「0 B 不等于空」的口径一致）。
#[must_use]
pub fn bundle_bytes(app: &Path) -> u64 {
    use rinse_core::{WalkOptions, Walker};
    // Homebrew Cask 会把 `/Applications/Foo.app` 做成指向 Caskroom 的符号链接：
    // 统计体积时要走到真实包，否则报告会把它记成 0 B。
    let target = std::fs::canonicalize(app).unwrap_or_else(|_| app.to_path_buf());
    crate::FastWalker
        .walk(&target, &WalkOptions::default())
        .map(|summary| summary.bytes)
        .unwrap_or(0)
}

/// 最近访问时间（Unix 秒）；文件系统不提供时为空。
#[must_use]
pub fn last_used_unix(app: &Path) -> Option<u64> {
    std::fs::metadata(app)
        .ok()?
        .accessed()
        .ok()?
        .duration_since(std::time::UNIX_EPOCH)
        .ok()
        .map(|duration| duration.as_secs())
}
