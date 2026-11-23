//! 卸载残留探测（`rinse spin` 的后端）：按 bundle id 在 `$HOME` 内做**精确名字匹配**。
//!
//! 只读：这里只做存在性检查与大小估算，**绝不删除任何文件**；
//! 输出里每条候选带 `path` / `category` / `bytes`，由报告层决定怎么展示。
//!
//! **M1 的残留候选全部在 `$HOME` 之内**。系统域 `/Library/LaunchAgents`、
//! `/Library/LaunchDaemons` 下的启动项需要管理员权限、且属于系统域，M2+ 才处理，
//! 这里刻意不产出它们的候选，保证「Rinse 报告的每一条路径都在 `$HOME` 下」这一不变量
//! 在 `spin` 上也不破例。
//!
//! 匹配规则是字面量相等（不做模糊/前缀/通配匹配）：
//! `id`、`<id>.plist`、`<id>.savedState`、`group.<id>`。
//!
//! # 「0 B 不等于空」
//!
//! 没有完全磁盘访问（FDA）时，`~/Library/Caches`、`~/Library/Containers` 下的目录能
//! `stat` 到（候选存在）却读不了内容，walker 只能给出 0 字节。这种 0 不是“空”，
//! 而是“读不到”。因此 [`uninstall_report_for_id`] / [`uninstall_report_for_app`] 会在
//! 这种情况下往 `report.notes` 追加一句说明——不改 `UninstallCandidate` 字段，
//! 保持 schema 稳定。

use std::path::Path;

use rinse_core::{
    FdaState, ResidueCategory, UninstallCandidate, UninstallReport, WalkOptions, Walker,
};

use crate::{FastWalker, PlatformError, bundle_info, stats};

/// 每一类残留相对 `$HOME` 的目录（目录内按名字匹配条目）。
const fn home_relative_dir(category: ResidueCategory) -> &'static str {
    match category {
        ResidueCategory::LaunchAgent => "Library/LaunchAgents",
        ResidueCategory::ApplicationSupport => "Library/Application Support",
        ResidueCategory::Preferences => "Library/Preferences",
        ResidueCategory::Caches => "Library/Caches",
        ResidueCategory::Containers => "Library/Containers",
        ResidueCategory::GroupContainers => "Library/Group Containers",
        ResidueCategory::SavedState => "Library/Saved Application State",
        ResidueCategory::Logs => "Library/Logs",
    }
}

/// 「0 B 可能只是读不到」的提示文案。
const PERMISSION_NOTE: &str = "未开启完全磁盘访问：标注 0 B 的候选项可能只是读不到大小，不代表为空（系统设置 → 隐私与安全性 → 完全磁盘访问）。";

/// 按 bundle id 找出全部残留候选（只读发现）。
///
/// 目录不存在或不可读时静默跳过：卸载某应用时它的残留本就不一定存在，
/// 不该因为一个目录不可读让整份报告失败。
#[must_use]
pub fn residue_candidates(bundle_id: &str, home: &Path) -> Vec<UninstallCandidate> {
    ResidueScan::run(bundle_id, home).candidates
}

/// 只给 bundle id 的残留报告（应用本体信息留空，`None`）。
#[must_use]
pub fn uninstall_report_for_id(bundle_id: &str, home: &Path) -> UninstallReport {
    let scan = ResidueScan::run(bundle_id, home);
    let mut report = UninstallReport::new(bundle_id.trim(), scan.candidates);
    add_permission_note(&mut report, home, scan.saw_unreadable);
    report
}

/// 给 `.app` 路径的残留报告：读 `Info.plist` 拿 id / 名字 / 版本，再查残留。
pub fn uninstall_report_for_app(app: &Path, home: &Path) -> Result<UninstallReport, PlatformError> {
    let info = bundle_info(app)?;
    let scan = ResidueScan::run(&info.id, home);
    let mut report = UninstallReport::new(info.id, scan.candidates);
    report.bundle_name = Some(info.name);
    if !info.version.is_empty() {
        report.bundle_version = Some(info.version);
    }
    report.bundle_path = Some(info.path);
    report.notes.push(
        "M1 的残留候选全部在 $HOME 之内；系统域 /Library 下的 LaunchAgents/LaunchDaemons 需要管理员权限，属于 M2+，本报告不包含。"
            .to_owned(),
    );
    add_permission_note(&mut report, home, scan.saw_unreadable);
    Ok(report)
}

/// 没有候选就别提示；否则「目录读不到」或「FDA 不是 Granted」时补一条说明。
fn add_permission_note(report: &mut UninstallReport, home: &Path, saw_unreadable: bool) {
    if report.candidates.is_empty() {
        return;
    }
    if saw_unreadable || stats::full_disk_access(home) != FdaState::Granted {
        report.notes.push(PERMISSION_NOTE.to_owned());
    }
}

/// 一次残留扫描的累积结果。
#[derive(Default)]
struct ResidueScan {
    candidates: Vec<UninstallCandidate>,
    /// 有没有遇到读不到大小的候选；用于决定是否加权限说明。
    saw_unreadable: bool,
}

impl ResidueScan {
    /// 在全部残留位置里查找 `bundle_id`，候选按路径排序。
    fn run(bundle_id: &str, home: &Path) -> Self {
        let mut scan = Self::default();
        let bundle_id = bundle_id.trim();
        if bundle_id.is_empty() {
            return scan;
        }
        for category in ResidueCategory::ALL {
            scan.scan_directory(category, &home.join(home_relative_dir(category)), bundle_id);
        }
        scan.candidates
            .sort_by(|left, right| left.path.cmp(&right.path));
        scan
    }

    /// 扫描一个目录的一级条目，按名字精确匹配。
    fn scan_directory(&mut self, category: ResidueCategory, directory: &Path, bundle_id: &str) {
        let Ok(entries) = std::fs::read_dir(directory) else {
            return;
        };
        for entry in entries.flatten() {
            let is_match = entry
                .file_name()
                .to_str()
                .is_some_and(|name| matches_bundle_id(name, bundle_id));
            if !is_match {
                continue;
            }
            let path = entry.path();
            let bytes = self.path_bytes(&path);
            self.candidates.push(UninstallCandidate {
                path,
                category,
                bytes,
            });
        }
    }

    /// 一个路径的字节数：目录用快遍历统计；文件用 metadata；失败按 0 计并标记「读不到」。
    fn path_bytes(&mut self, path: &Path) -> u64 {
        match std::fs::symlink_metadata(path) {
            Ok(meta) if meta.is_dir() => self.directory_bytes(path),
            Ok(meta) => meta.len(),
            Err(_) => {
                self.saw_unreadable = true;
                0
            }
        }
    }

    fn directory_bytes(&mut self, path: &Path) -> u64 {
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
    }
}

/// 名字是否属于该 bundle id 的残留（字面量匹配，不做模糊匹配）。
fn matches_bundle_id(name: &str, bundle_id: &str) -> bool {
    name == bundle_id
        || name == format!("{bundle_id}.plist")
        || name == format!("{bundle_id}.savedState")
        || name == format!("group.{bundle_id}")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn matches_only_literal_forms() {
        let id = "com.example.demo";
        assert!(matches_bundle_id(id, id));
        assert!(matches_bundle_id("com.example.demo.plist", id));
        assert!(matches_bundle_id("com.example.demo.savedState", id));
        assert!(matches_bundle_id("group.com.example.demo", id));
        assert!(!matches_bundle_id("com.example.demo.helper", id));
        assert!(!matches_bundle_id("com.example.demo2", id));
        assert!(!matches_bundle_id("group.com.example.demo.helper", id));
    }
}
