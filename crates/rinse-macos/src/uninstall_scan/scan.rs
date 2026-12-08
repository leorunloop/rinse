//! 单个应用的彻底卸载扫描：目录矩阵 → 匹配置信度 → 稳定排序的只读清单。

use std::path::{Path, PathBuf};

use rinse_core::{
    InstalledApp, MatchConfidence, RunningAppProcess, UninstallCategory, UninstallItem,
    UninstallPlanReport, WalkOptions, Walker, stable_path_id,
};

use super::fsutil::{is_symlink, parent_is_writable};
use super::matching::MatchSignals;
use super::roots::{CategoryRoot, UninstallRoots};
use crate::apps::{installed_app_with_signals, list_installed_bundle_ids};
use crate::bundles::{BundleSignals, bundle_info};
use crate::pkg_receipts::{PkgReceipt, matching_receipts, read_receipts};
use crate::processes::running_app_processes;
use crate::{FastWalker, PlatformError, stats};

/// 「0 B 可能只是读不到」的提示文案，与 legacy 残留发现保持一致。
const PERMISSION_NOTE: &str = "未开启完全磁盘访问：标注 0 B 的候选项可能只是读不到大小，不代表为空（系统设置 → 隐私与安全性 → 完全磁盘访问）。";

/// `$HOME` 下不参与卸载扫描的受保护 dot 项。
const PROTECTED_DOT_ENTRIES: &[&str] = &[
    ".ssh", ".gnupg", ".aws", ".kube", ".docker", ".config", ".cache", ".local", ".Trash",
];

/// 扫描一个应用并生成只读卸载计划。
pub(crate) fn scan_app(
    app_path: &Path,
    home: &Path,
    roots: &UninstallRoots,
) -> Result<UninstallPlanReport, PlatformError> {
    let (app, signals) = installed_app_with_signals(app_path, &roots.app_roots.homebrew)?;
    let installed_bundle_ids = list_installed_bundle_ids(&roots.app_roots);
    let matching = MatchSignals::new(&signals, &app, &installed_bundle_ids);

    let mut scan = ScanState::new(home, roots, &matching);
    scan.add_app_bundle(&app);
    for category_root in roots.user_roots() {
        scan.scan_category(&category_root);
    }
    for category_root in roots.dot_roots() {
        scan.scan_category(&category_root);
    }
    for category_root in roots.system_roots() {
        if category_root.category == UninstallCategory::SystemExtensions {
            scan.scan_system_extensions(&category_root.path);
        } else {
            scan.scan_category(&category_root);
        }
    }
    scan.scan_home_dot_entries();
    scan.scan_var_temp_cache();
    let pkg_receipt_ids = scan.scan_pkg_receipts(&app);

    let processes = matching_processes(&app, &signals);
    let mut notes = scan.notes(&app);
    notes.sort();
    notes.dedup();

    Ok(UninstallPlanReport::new(
        app,
        processes,
        scan.finish_items(),
        pkg_receipt_ids,
        notes,
    ))
}

/// 一条待插入的条目；体积已算好，插入时只做去重与管理员判定。
struct ItemDraft {
    path: PathBuf,
    category: UninstallCategory,
    confidence: MatchConfidence,
    match_reason: String,
    bytes: u64,
}

/// 一次扫描的累积状态。
struct ScanState<'a> {
    home: &'a Path,
    roots: &'a UninstallRoots,
    matching: &'a MatchSignals,
    items: Vec<UninstallItem>,
    seen: Vec<PathBuf>,
    saw_unreadable: bool,
    bom_degraded: bool,
}

impl<'a> ScanState<'a> {
    fn new(home: &'a Path, roots: &'a UninstallRoots, matching: &'a MatchSignals) -> Self {
        Self {
            home,
            roots,
            matching,
            items: Vec::new(),
            seen: Vec::new(),
            saw_unreadable: false,
            bom_degraded: false,
        }
    }

    fn add_app_bundle(&mut self, app: &InstalledApp) {
        let path = rinse_core::scope::normalize_lexical(&app.path);
        if self.seen.contains(&path) {
            return;
        }
        self.seen.push(path.clone());
        self.items.push(UninstallItem {
            id: stable_path_id("uninstall", &path),
            path,
            category: UninstallCategory::AppBundle,
            bytes: app.bundle_bytes,
            confidence: MatchConfidence::Exact,
            match_reason: "应用本体".to_owned(),
            requires_admin: !parent_is_writable(&app.path),
            default_checked: true,
        });
    }

    /// 扫描一个类别根的直接子项。
    fn scan_category(&mut self, category_root: &CategoryRoot) {
        let Ok(entries) = std::fs::read_dir(&category_root.path) else {
            return;
        };
        for entry in entries.flatten() {
            if is_symlink(&entry.path()) {
                continue;
            }
            let name = entry.file_name().to_string_lossy().into_owned();
            let Some((confidence, reason)) =
                self.matching.match_entry(category_root.category, &name)
            else {
                continue;
            };
            self.add_item(&entry.path(), category_root.category, confidence, reason);
        }
    }

    /// `/Library/SystemExtensions/<UUID>/<id>.systemextension`：按扩展自身的 Bundle ID 匹配。
    fn scan_system_extensions(&mut self, root: &Path) {
        let Ok(entries) = std::fs::read_dir(root) else {
            return;
        };
        for entry in entries.flatten() {
            if !entry.path().is_dir() || is_symlink(&entry.path()) {
                continue;
            }
            let Ok(children) = std::fs::read_dir(entry.path()) else {
                continue;
            };
            for child in children.flatten() {
                if child
                    .path()
                    .extension()
                    .is_none_or(|ext| ext != "systemextension")
                    || is_symlink(&child.path())
                {
                    continue;
                }
                let Some(info) = bundle_info(&child.path()).ok() else {
                    continue;
                };
                let Some((confidence, reason)) = self
                    .matching
                    .match_entry(UninstallCategory::SystemExtensions, &info.id)
                else {
                    continue;
                };
                self.add_item(
                    &child.path(),
                    UninstallCategory::SystemExtensions,
                    confidence,
                    reason,
                );
            }
        }
    }

    /// `$HOME` 下直接的隐藏配置项（`~/.vscode`、`~/.npm` 等）。
    fn scan_home_dot_entries(&mut self) {
        let Ok(entries) = std::fs::read_dir(self.home) else {
            return;
        };
        for entry in entries.flatten() {
            let name = entry.file_name().to_string_lossy().into_owned();
            if !name.starts_with('.')
                || name == "."
                || name == ".."
                || PROTECTED_DOT_ENTRIES.contains(&name.as_str())
                || is_symlink(&entry.path())
            {
                continue;
            }
            let Some((confidence, reason)) = self
                .matching
                .match_entry(UninstallCategory::UnixDotConfig, &name)
            else {
                continue;
            };
            self.add_item(
                &entry.path(),
                UninstallCategory::UnixDotConfig,
                confidence,
                reason,
            );
        }
    }

    /// `/private/var/folders/<xx>/<yy>/C/<bundle>` 下的临时缓存。
    fn scan_var_temp_cache(&mut self) {
        for entry in walkdir::WalkDir::new(&self.roots.var_folders)
            .max_depth(3)
            .into_iter()
            .filter_map(Result::ok)
        {
            if entry.file_name() != "C" || !entry.file_type().is_dir() {
                continue;
            }
            let Ok(children) = std::fs::read_dir(entry.path()) else {
                continue;
            };
            for child in children.flatten() {
                if is_symlink(&child.path()) {
                    continue;
                }
                let name = child.file_name().to_string_lossy().into_owned();
                let Some((confidence, reason)) = self
                    .matching
                    .match_entry(UninstallCategory::VarTempCache, &name)
                else {
                    continue;
                };
                self.add_item(
                    &child.path(),
                    UninstallCategory::VarTempCache,
                    confidence,
                    reason,
                );
            }
        }
    }

    /// `.pkg` 回执与 BOM 精确路径。
    fn scan_pkg_receipts(&mut self, app: &InstalledApp) -> Vec<String> {
        let receipts = read_receipts(&self.roots.receipts);
        let matched = matching_receipts(&receipts, &self.matching.bundle_ids, &app.path);
        let mut pkg_ids = Vec::new();
        for receipt in &matched {
            pkg_ids.push(receipt.pkg_id.clone());
            self.add_receipt_item(receipt);
            if receipt.paths.is_empty() {
                self.bom_degraded = true;
            }
            for path in &receipt.paths {
                if path == &app.path || path.starts_with(&app.path) {
                    continue;
                }
                let Some(category) = self.roots.category_for_path(path) else {
                    continue;
                };
                self.add_item(
                    path,
                    category,
                    MatchConfidence::Exact,
                    format!(".pkg BOM 记录的专属路径（{}）", receipt.pkg_id),
                );
            }
        }
        pkg_ids.sort();
        pkg_ids.dedup();
        pkg_ids
    }

    fn add_receipt_item(&mut self, receipt: &PkgReceipt) {
        self.add_item(
            &receipt.plist_path,
            UninstallCategory::PkgReceipts,
            MatchConfidence::Exact,
            format!(".pkg 安装回执（{}）", receipt.pkg_id),
        );
    }

    /// 加入一条条目；已出现过的路径、符号链接与越界路径直接跳过。
    fn add_item(
        &mut self,
        path: &Path,
        category: UninstallCategory,
        confidence: MatchConfidence,
        match_reason: String,
    ) {
        let normalized = rinse_core::scope::normalize_lexical(path);
        if self.roots.is_whitelist_root(&normalized)
            || self.seen.contains(&normalized)
            || is_symlink(&normalized)
        {
            return;
        }
        let bytes = self.path_bytes(&normalized);
        let item = ItemDraft {
            path: normalized,
            category,
            confidence,
            match_reason,
            bytes,
        };
        self.insert(item);
    }

    fn insert(&mut self, draft: ItemDraft) {
        if self.seen.contains(&draft.path) {
            return;
        }
        self.seen.push(draft.path.clone());
        self.items.push(UninstallItem {
            id: stable_path_id("uninstall", &draft.path),
            requires_admin: draft.category.is_system() || !parent_is_writable(&draft.path),
            default_checked: draft.confidence == MatchConfidence::Exact,
            path: draft.path,
            category: draft.category,
            bytes: draft.bytes,
            confidence: draft.confidence,
            match_reason: draft.match_reason,
        });
    }

    fn path_bytes(&mut self, path: &Path) -> u64 {
        let Ok(meta) = std::fs::symlink_metadata(path) else {
            self.saw_unreadable = true;
            return 0;
        };
        if meta.is_dir() {
            match FastWalker.walk(path, &WalkOptions::default()) {
                Ok(summary) => {
                    self.saw_unreadable |= summary.unreadable_dirs > 0;
                    summary.bytes
                }
                Err(_) => {
                    self.saw_unreadable = true;
                    0
                }
            }
        } else {
            meta.len()
        }
    }

    fn finish_items(mut self) -> Vec<UninstallItem> {
        self.items.sort_by(|left, right| {
            left.category
                .order()
                .cmp(&right.category.order())
                .then_with(|| right.bytes.cmp(&left.bytes))
                .then_with(|| left.path.cmp(&right.path))
        });
        self.items
    }

    fn notes(&self, app: &InstalledApp) -> Vec<String> {
        let mut notes = Vec::new();
        if !self.items.is_empty()
            && (self.saw_unreadable
                || stats::full_disk_access(self.home) != rinse_core::FdaState::Granted)
        {
            notes.push(PERMISSION_NOTE.to_owned());
        }
        if self.bom_degraded {
            notes.push(
                "部分 .pkg 回执的 BOM 路径未能解析：已保留回执 ID，但可能漏掉安装时释放的文件。"
                    .to_owned(),
            );
        }
        if app.has_official_uninstaller {
            notes.push("应用包内提供官方卸载器，建议优先使用它处理后台服务与系统扩展。".to_owned());
        }
        if app.has_system_extension {
            notes.push("应用包含系统扩展，卸载后可能需要在系统设置中确认扩展已移除。".to_owned());
        }
        notes
    }
}

/// 过滤出属于该应用的主进程与同 Bundle 前缀 Helper。
fn matching_processes(app: &InstalledApp, signals: &BundleSignals) -> Vec<RunningAppProcess> {
    let mut processes: Vec<RunningAppProcess> = running_app_processes()
        .into_iter()
        .filter(|process| {
            super::process_match::process_matches(
                process,
                &app.path,
                &app.bundle_id,
                &signals.child_bundle_ids,
            )
        })
        .collect();
    processes.sort_by_key(|process| process.pid);
    processes
}
