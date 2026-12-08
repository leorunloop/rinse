//! 孤立残留反向扫描：活跃指纹库 → 系统/公共白名单 → 按原应用归组。
//!
//! 只读；所有条目默认不勾选，用户必须逐组审阅。

use std::path::{Path, PathBuf};
use std::time::{Duration, SystemTime};

use rinse_core::{
    FdaState, MatchConfidence, OrphanGroup, OrphanScanReport, UninstallCategory, UninstallItem,
    stable_path_id, unix_now,
};

use super::fsutil::{is_symlink, parent_is_writable, path_bytes};
use super::matching::{normalize_name, strip_known_suffixes, vendor_token};
use super::orphans_whitelist::is_public_component;
use super::roots::UninstallRoots;
use crate::bundles::{
    BundleSignals, HomebrewCaskIndex, bundle_info, bundle_signals_with_cask_index,
};
use crate::stats;

/// 「0 B 可能只是读不到」的提示文案。
const PERMISSION_NOTE: &str = "未开启完全磁盘访问：标注 0 B 的候选项可能只是读不到大小，不代表为空（系统设置 → 隐私与安全性 → 完全磁盘访问）。";

/// 反向域名的一级后缀；用于把目录名推断成 Bundle ID。
const DOMAIN_TLDS: &[&str] = &[
    "com", "org", "net", "io", "me", "co", "dev", "app", "ai", "so", "xyz", "tv", "us", "uk", "de",
    "fr", "jp", "cn",
];

/// 扫描孤立残留。
#[must_use]
pub fn scan_orphans(home: &Path, roots: &UninstallRoots) -> OrphanScanReport {
    let active = ActiveSet::build(roots);
    let mut state = OrphanState::new();

    for root in reverse_roots(roots) {
        state.scan_root(&root, &active);
    }

    let mut notes = vec![
        "孤立残留按反向域名或名称推断归组，默认全部不勾选；请逐组确认后再移入废纸篓。".to_owned(),
    ];
    if state.saw_unreadable || stats::full_disk_access(home) != FdaState::Granted {
        notes.push(PERMISSION_NOTE.to_owned());
    }
    notes.sort();
    notes.dedup();

    OrphanScanReport {
        schema_version: rinse_core::SCHEMA_VERSION,
        scanned_at_unix: unix_now(),
        groups: state.finish_groups(),
        notes,
    }
}

/// 活跃应用名称后常见的衍生子组件后缀（`Lark` → `LarkShell` 等）。
const ACTIVE_DERIVATIVE_SUFFIXES: &[&str] = &[
    "shell",
    "helper",
    "updater",
    "launcher",
    "agent",
    "daemon",
    "service",
    "renderer",
    "gpu",
    "plugin",
    "extension",
    "crashpad",
    "shipit",
];

/// 活跃应用指纹库（主 Bundle ID、规范化名称、厂商 token）。
struct ActiveSet {
    ids: Vec<String>,
    groups: Vec<String>,
    names: Vec<String>,
    vendors: Vec<String>,
}

impl ActiveSet {
    fn build(roots: &UninstallRoots) -> Self {
        let mut set = Self {
            ids: Vec::new(),
            groups: Vec::new(),
            names: Vec::new(),
            vendors: Vec::new(),
        };

        // 第三方应用取完整信号（子 Bundle ID + App Groups）；系统应用只需主 ID，
        // 它们本来就在 `com.apple.*` 白名单里。
        let cask_index = HomebrewCaskIndex::from_roots(&roots.app_roots.homebrew);
        for root in &roots.app_roots.applications {
            for app in one_level_apps(root) {
                if let Ok(signals) = bundle_signals_with_cask_index(&app, &cask_index) {
                    set.add_signals(&signals, &app);
                } else if let Ok(info) = bundle_info(&app) {
                    set.add_info(&info.id, &info.name, &app);
                }
            }
        }

        let mut system_roots = roots.system_app_roots.clone();
        system_roots.extend(roots.core_services.iter().cloned());
        for root in system_roots {
            for app in one_level_apps(&root) {
                if let Ok(info) = bundle_info(&app) {
                    set.add_info(&info.id, &info.name, &app);
                }
            }
        }

        set.ids.sort();
        set.ids.dedup();
        set.groups.sort();
        set.groups.dedup();
        set.names.sort();
        set.names.dedup();
        set.vendors.sort();
        set.vendors.dedup();
        set
    }

    fn add_signals(&mut self, signals: &BundleSignals, app: &Path) {
        self.add_info(&signals.info.id, &signals.info.name, app);
        self.ids.extend(signals.child_bundle_ids.iter().cloned());
        self.groups.extend(signals.app_groups.iter().cloned());
        let executable = normalize_name(&signals.executable);
        if executable.len() > 3 && !self.names.contains(&executable) {
            self.names.push(executable);
        }
    }

    fn add_info(&mut self, id: &str, name: &str, app: &Path) {
        self.ids.push(id.to_owned());
        for candidate in [
            name,
            id,
            app.file_stem().and_then(|s| s.to_str()).unwrap_or_default(),
        ] {
            let normalized = normalize_name(candidate);
            if !normalized.is_empty() && !self.names.contains(&normalized) {
                self.names.push(normalized);
            }
        }
        if let Some(vendor) = vendor_token(id) {
            self.vendors.push(vendor);
        }
    }

    /// 条目是否命中活跃指纹。
    fn contains(&self, name: &str) -> bool {
        let stem = strip_known_suffixes(name);
        if self.ids.iter().any(|id| {
            stem == *id || stem.starts_with(&format!("{id}.")) || stem.ends_with(&format!(".{id}"))
        }) {
            return true;
        }
        if self.groups.iter().any(|group| {
            stem == *group
                || stem.ends_with(&format!(".{group}"))
                || stem == format!("group.{group}")
        }) {
            return true;
        }
        let normalized = normalize_name(&stem);
        if self.names.contains(&normalized) {
            return true;
        }
        // `LarkShell` / `LarkHelper` 这类活跃应用衍生的后台组件：
        // 规范化名以 ≥4 字符的应用名开头，且剩余部分正好是已知后缀。
        if self.names.iter().any(|active| {
            active.chars().count() >= 4
                && normalized.starts_with(active)
                && normalized.len() > active.len()
                && ACTIVE_DERIVATIVE_SUFFIXES.contains(&&normalized[active.len()..])
        }) {
            return true;
        }
        self.vendors.contains(&normalized)
    }
}

/// 反向扫描的根：用户高发残留目录 + 系统域启动项/支持目录。
fn reverse_roots(roots: &UninstallRoots) -> Vec<(UninstallCategory, PathBuf)> {
    let user_categories = [
        UninstallCategory::ApplicationSupport,
        UninstallCategory::Caches,
        UninstallCategory::Preferences,
        UninstallCategory::PreferencesByHost,
        UninstallCategory::Containers,
        UninstallCategory::GroupContainers,
        UninstallCategory::SavedState,
        UninstallCategory::HttpStorages,
        UninstallCategory::WebKit,
        UninstallCategory::Logs,
        UninstallCategory::LaunchAgent,
    ];
    let system_categories = [
        UninstallCategory::SystemLaunchAgent,
        UninstallCategory::SystemLaunchDaemon,
        UninstallCategory::SystemApplicationSupport,
        UninstallCategory::PrivilegedHelperTools,
    ];
    roots
        .user_roots()
        .into_iter()
        .filter(|root| user_categories.contains(&root.category))
        .chain(
            roots
                .system_roots()
                .into_iter()
                .filter(|root| system_categories.contains(&root.category)),
        )
        .map(|root| (root.category, root.path))
        .collect()
}

/// 一次孤立扫描的累积状态。
struct OrphanState {
    builders: Vec<GroupBuilder>,
    seen_paths: Vec<PathBuf>,
    saw_unreadable: bool,
}

impl OrphanState {
    fn new() -> Self {
        Self {
            builders: Vec::new(),
            seen_paths: Vec::new(),
            saw_unreadable: false,
        }
    }

    fn scan_root(&mut self, root: &(UninstallCategory, PathBuf), active: &ActiveSet) {
        let (category, directory) = root;
        let Ok(entries) = std::fs::read_dir(directory) else {
            return;
        };
        for entry in entries.flatten() {
            let path = entry.path();
            if is_symlink(&path) {
                continue;
            }
            let name = entry.file_name().to_string_lossy().into_owned();
            if name == "ByHost" || is_public_component(&name) || active.contains(&name) {
                continue;
            }
            self.add_candidate(&path, *category, &name);
        }
    }

    fn add_candidate(&mut self, path: &Path, category: UninstallCategory, name: &str) {
        let normalized = rinse_core::scope::normalize_lexical(path);
        if self.seen_paths.contains(&normalized) {
            return;
        }
        let (bytes, unreadable) = path_bytes(&normalized);
        self.saw_unreadable |= unreadable;
        self.seen_paths.push(normalized.clone());

        let (key, inferred_name, inferred_bundle_id) = infer_group(name);
        let item = UninstallItem {
            id: stable_path_id("orphan", &normalized),
            path: normalized,
            category,
            bytes,
            confidence: MatchConfidence::Heuristic,
            match_reason: "孤立残留：未找到对应已安装应用，建议确认".to_owned(),
            requires_admin: category.is_system() || !parent_is_writable(path),
            default_checked: false,
        };
        let modified = std::fs::metadata(path)
            .and_then(|meta| meta.modified())
            .ok();

        if let Some(builder) = self.builders.iter_mut().find(|builder| builder.key == key) {
            builder.push(item, modified);
        } else {
            self.builders.push(GroupBuilder::new(
                key,
                inferred_name,
                inferred_bundle_id,
                item,
                modified,
            ));
        }
    }

    fn finish_groups(mut self) -> Vec<OrphanGroup> {
        self.builders.sort_by(|left, right| {
            right
                .total_bytes()
                .cmp(&left.total_bytes())
                .then_with(|| left.inferred_name.cmp(&right.inferred_name))
        });
        self.builders
            .into_iter()
            .map(GroupBuilder::finish)
            .collect()
    }
}

/// 一组正在聚合的孤立残留。
struct GroupBuilder {
    key: String,
    inferred_name: String,
    inferred_bundle_id: Option<String>,
    items: Vec<UninstallItem>,
    newest_modified: Option<SystemTime>,
}

impl GroupBuilder {
    fn new(
        key: String,
        inferred_name: String,
        inferred_bundle_id: Option<String>,
        item: UninstallItem,
        modified: Option<SystemTime>,
    ) -> Self {
        let mut builder = Self {
            key,
            inferred_name,
            inferred_bundle_id,
            items: Vec::new(),
            newest_modified: None,
        };
        builder.push(item, modified);
        builder
    }

    fn push(&mut self, item: UninstallItem, modified: Option<SystemTime>) {
        self.items.push(item);
        if let Some(modified) = modified
            && self
                .newest_modified
                .is_none_or(|current| modified > current)
        {
            self.newest_modified = Some(modified);
        }
    }

    fn total_bytes(&self) -> u64 {
        self.items
            .iter()
            .fold(0_u64, |sum, item| sum.saturating_add(item.bytes))
    }

    fn finish(mut self) -> OrphanGroup {
        self.items.sort_by(|left, right| {
            left.category
                .order()
                .cmp(&right.category.order())
                .then_with(|| right.bytes.cmp(&left.bytes))
                .then_with(|| left.path.cmp(&right.path))
        });
        OrphanGroup::new(
            self.inferred_name,
            self.inferred_bundle_id,
            age_days(self.newest_modified),
            self.items,
        )
    }
}

/// 从目录名推断分组键、展示名与 Bundle ID。
fn infer_group(name: &str) -> (String, String, Option<String>) {
    let mut stem = strip_known_suffixes(name);
    loop {
        if let Some(rest) = stem.strip_prefix("group.") {
            stem = rest.to_owned();
            continue;
        }
        if let Some(rest) = strip_team_id_prefix(&stem) {
            stem = rest.to_owned();
            continue;
        }
        break;
    }

    let parts: Vec<&str> = stem.split('.').collect();
    if parts.len() >= 3 && DOMAIN_TLDS.contains(&parts[0]) {
        let key = stem.to_ascii_lowercase();
        let inferred_name = parts.last().copied().unwrap_or(&key).to_owned();
        (key.clone(), inferred_name, Some(key))
    } else {
        let normalized = normalize_name(&stem);
        (normalized, stem, None)
    }
}

/// Team ID 常见形式：10 位大写字母/数字，后接反向域名。
fn strip_team_id_prefix(stem: &str) -> Option<&str> {
    let (prefix, rest) = stem.split_once('.')?;
    if prefix.len() == 10
        && prefix
            .chars()
            .all(|ch| ch.is_ascii_uppercase() || ch.is_ascii_digit())
        && DOMAIN_TLDS.contains(&rest.split('.').next()?)
    {
        Some(rest)
    } else {
        None
    }
}

fn one_level_apps(root: &Path) -> Vec<PathBuf> {
    let Ok(entries) = std::fs::read_dir(root) else {
        return Vec::new();
    };
    entries
        .flatten()
        .map(|entry| entry.path())
        .filter(|path| path.extension().is_some_and(|ext| ext == "app"))
        .collect()
}

fn age_days(newest: Option<SystemTime>) -> Option<u64> {
    let newest = newest?;
    let age = SystemTime::now()
        .duration_since(newest)
        .unwrap_or(Duration::ZERO);
    Some(age.as_secs() / 86_400)
}
