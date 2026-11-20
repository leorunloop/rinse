//! M1 的硬编码扫描目标表：11 个 id，按真实存在的路径展开为若干 `TargetSpec`。
//!
//! 规则（见 `docs/scan-targets.md`）：
//! - 不读配置、不接受用户自定义路径、不做通配符匹配；
//! - 路径不存在是正常情况（walker 返回空 `WalkSummary`），不报错、不影响其他目标；
//! - 同一个 id 可以展开成多条 spec（`pkg-manager-caches` 3 条、`app-support-caches` N 条）。

use std::path::{Path, PathBuf};

use rinse_core::{EntryKind, Panel, Risk, TargetSpec};

use crate::paths::library_subpath;

/// 缓存类目标的通用面板集合。
const CACHE_PANELS: [Panel; 3] = [Panel::Quick, Panel::Standard, Panel::Heavy];

/// 构建 M1 的目标表。
///
/// `app-support-caches` 依赖 `home` 下实际存在的一级子目录，其余目标即使路径不存在
/// 也会产出 spec（保留 id 的稳定语义，由 walker 返回空结果）。
#[must_use]
pub fn targets_for(home: &Path) -> Vec<TargetSpec> {
    let mut targets = Vec::new();

    targets.push(TargetSpec::new(
        "user-caches",
        "用户缓存",
        EntryKind::Cache,
        Risk::Safe,
        library_subpath(home, "Caches"),
        Panel::ALL.to_vec(),
        "应用缓存，按定义可重建；四个面板都覆盖的主战场",
    ));

    targets.extend(app_support_cache_specs(home));

    targets.push(TargetSpec::new(
        "user-logs",
        "用户日志",
        EntryKind::Log,
        Risk::Safe,
        library_subpath(home, "Logs"),
        Panel::ALL.to_vec(),
        "崩溃日志与诊断日志；系统不会自动回收，需要清理",
    ));

    targets.push(TargetSpec::new(
        "saved-state",
        "窗口恢复状态",
        EntryKind::SavedState,
        Risk::Caution,
        library_subpath(home, "Saved Application State"),
        vec![Panel::Standard, Panel::Heavy],
        "应用窗口恢复状态；删除不影响应用本体，但下次启动会丢恢复窗口",
    ));

    targets.push(TargetSpec::new(
        "xcode-derived",
        "Xcode 派生数据",
        EntryKind::DerivedData,
        Risk::Safe,
        library_subpath(home, "Developer/Xcode/DerivedData"),
        vec![Panel::Standard, Panel::Heavy],
        "构建产物与索引；删除后下次编译会重建（首次编译变慢）",
    ));

    targets.push(TargetSpec::new(
        "xcode-archives",
        "Xcode 归档",
        EntryKind::Archive,
        Risk::Caution,
        library_subpath(home, "Developer/Xcode/Archives"),
        vec![Panel::Heavy],
        "归档产物与 dSYM；删除后已发布版本的符号文件无法再生成，只进强力洗",
    ));

    targets.push(TargetSpec::new(
        "ios-device-support",
        "iOS 设备支持",
        EntryKind::DeviceSupport,
        Risk::Caution,
        library_subpath(home, "Developer/Xcode/iOS DeviceSupport"),
        vec![Panel::Heavy],
        "真机调试的符号缓存；重新插设备会重建，代价是需要重新处理",
    ));

    targets.push(TargetSpec::new(
        "simulator-caches",
        "模拟器缓存",
        EntryKind::Cache,
        Risk::Caution,
        library_subpath(home, "Developer/CoreSimulator/Caches"),
        vec![Panel::Standard, Panel::Heavy],
        "模拟器运行时缓存；重建可能涉及下载运行时，因此不降为 Safe",
    ));

    targets.push(TargetSpec::new(
        "homebrew-cache",
        "Homebrew 缓存",
        EntryKind::Cache,
        Risk::Safe,
        library_subpath(home, "Caches/Homebrew"),
        CACHE_PANELS.to_vec(),
        "Homebrew 下载缓存；物理嵌套在 user-caches 内，由 planner 做嵌套去重",
    ));

    for path in pkg_manager_cache_paths(home) {
        targets.push(TargetSpec::new(
            "pkg-manager-caches",
            "包管理器缓存",
            EntryKind::Cache,
            Risk::Safe,
            path,
            CACHE_PANELS.to_vec(),
            "可重新下载的包缓存（Cargo / npm / pnpm）",
        ));
    }

    targets.push(TargetSpec::new(
        "trash",
        "废纸篓",
        EntryKind::Trash,
        Risk::High,
        home.join(".Trash"),
        Vec::new(),
        "废纸篓内容属于用户数据，M1 永不扫描、不处理",
    ));

    targets
}

/// `~/Library/Application Support` 下名为 `Cache` / `Caches` 的一级子目录。
///
/// 只取缓存目录本身，绝不整目录扫描 `Application Support`（那里有应用配置与本地数据库）。
/// 名字匹配按 ASCII 大小写不敏感（macOS 默认文件系统大小写不敏感）。
fn app_support_cache_specs(home: &Path) -> Vec<TargetSpec> {
    let root = library_subpath(home, "Application Support");
    let mut dirs: Vec<PathBuf> = Vec::new();

    if let Ok(entries) = std::fs::read_dir(&root) {
        for entry in entries.flatten() {
            if !entry.file_type().is_ok_and(|kind| kind.is_dir()) {
                continue;
            }
            let name = entry.file_name();
            let Some(name) = name.to_str() else {
                continue;
            };
            if name.eq_ignore_ascii_case("cache") || name.eq_ignore_ascii_case("caches") {
                dirs.push(entry.path());
            }
        }
    }
    dirs.sort();

    dirs.into_iter()
        .map(|dir| {
            TargetSpec::new(
                "app-support-caches",
                "应用缓存",
                EntryKind::Cache,
                Risk::Safe,
                dir,
                vec![Panel::Standard, Panel::Heavy],
                "应用自建的 Cache/Caches 目录；可重建",
            )
        })
        .collect()
}

/// `pkg-manager-caches` 的三条真实路径。
fn pkg_manager_cache_paths(home: &Path) -> [PathBuf; 3] {
    [
        home.join(".cargo").join("registry").join("cache"),
        home.join(".npm").join("_cacache"),
        library_subpath(home, "pnpm/store"),
    ]
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn returns_stable_ids_without_any_filesystem() {
        // `app-support-caches` 依赖实际存在的一级 Cache/Caches 子目录，此处不产出；
        // 它的展开行为由 `tests/platform.rs` 的 fixture 测试覆盖。
        let home = Path::new("/Users/example");
        let targets = targets_for(home);
        assert_eq!(targets.len(), 12);
        let mut ids: Vec<&str> = targets.iter().map(|target| target.id.as_str()).collect();
        ids.sort_unstable();
        ids.dedup();
        assert_eq!(
            ids,
            [
                "homebrew-cache",
                "ios-device-support",
                "pkg-manager-caches",
                "saved-state",
                "simulator-caches",
                "trash",
                "user-caches",
                "user-logs",
                "xcode-archives",
                "xcode-derived",
            ]
        );
    }
}
