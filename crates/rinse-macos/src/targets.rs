//! M1 的硬编码扫描目标表：11 个 id，按真实存在的路径展开为若干 `TargetSpec`。
//!
//! 规则：
//! - 不读配置、不接受用户自定义路径、不做通配符匹配；
//! - 路径不存在是正常情况（walker 返回空 `WalkSummary`），不报错、不影响其他目标；
//! - 同一个 id 可以展开成多条 spec（`pkg-manager-caches` 3 条、`app-support-caches` N 条）。
//!
//! 文件前半是目标表本身（每个 id 一行静态数据），后半是把它们落到具体路径上的装配逻辑。

use std::path::{Path, PathBuf};

use rinse_core::{EntryKind, Panel, Risk, RiskOverride, TargetSpec};

use crate::paths::library_subpath;

/// 四个面板都参与。
const EVERY_PANEL: &[Panel] = &Panel::ALL;
/// 一键档都参与，轻柔洗除外。
const UNATTENDED_PANELS: &[Panel] = &[Panel::Quick, Panel::Standard, Panel::Heavy];
/// 快洗不碰，标准洗起参与。
const STANDARD_AND_HEAVY: &[Panel] = &[Panel::Standard, Panel::Heavy];
/// 只进强力洗。
const HEAVY_ONLY: &[Panel] = &[Panel::Heavy];
/// 不参与任何面板。
const NO_PANEL: &[Panel] = &[];

/// 目标表里的一行：一个 id 除路径之外的全部信息。
struct TargetRow {
    id: &'static str,
    title: &'static str,
    kind: EntryKind,
    risk: Risk,
    panels: &'static [Panel],
    note: &'static str,
    /// 子项级升险例外；空表示整个目标同风险。
    overrides: &'static [(&'static str, Risk)],
}

impl TargetRow {
    /// 落到一条具体路径上。
    fn at(&self, path: PathBuf) -> TargetSpec {
        TargetSpec {
            id: self.id.into(),
            title: self.title.to_owned(),
            kind: self.kind,
            risk: self.risk,
            path,
            panels: self.panels.to_vec(),
            note: self.note.to_owned(),
            risk_overrides: self
                .overrides
                .iter()
                .map(|(relative_path, risk)| RiskOverride {
                    relative_path: (*relative_path).to_owned(),
                    risk: *risk,
                })
                .collect(),
        }
    }
}

const USER_CACHES: TargetRow = TargetRow {
    id: "user-caches",
    title: "用户缓存",
    kind: EntryKind::Cache,
    risk: Risk::Safe,
    panels: EVERY_PANEL,
    note: "应用缓存，按定义可重建；四个面板都覆盖的主战场",
    overrides: CACHE_RISK_OVERRIDES,
};

/// `~/Library/Caches` 下「删了要付代价」的子项，命中即从 `Safe` 升为 `Caution`。
///
/// 判据是「移出后是否需要手动执行安装命令、是否影响离线装包或丢掉硬链接共享块」，
/// 而不是「它在不在 Caches 目录里」。浏览器网页缓存、更新残留、`go-build`
/// 移出后都会自动静默重建，因此不在此列。
const CACHE_RISK_OVERRIDES: &[(&str, Risk)] = &[
    // 浏览器运行时二进制：移出后 e2e 测试直接报「浏览器未安装」，要重新 bootstrap。
    ("ms-playwright", Risk::Caution),
    ("puppeteer", Risk::Caution),
    ("Cypress", Risk::Caution),
    // pnpm 全局内容寻址仓库：移出后离线无法装包，且已装依赖靠硬链接共享块，不省空间。
    ("pnpm/store", Risk::Caution),
    // Go 构建缓存：移出后所有包要重新编译，一次全量构建可能几十分钟。
    // 实测是 `~/Library/Caches` 里最大的一项（常达数十 GB），最容易被「安全缓存」误伤。
    ("go-build", Risk::Caution),
    // 其他开发工具链的构建 / 索引缓存：同理，删了要重新分析或重新下载。
    ("gopls", Risk::Caution),
    ("node-gyp", Risk::Caution),
    ("electron", Risk::Caution),
    ("Codex", Risk::Caution),
];

const APP_SUPPORT_CACHES: TargetRow = TargetRow {
    id: "app-support-caches",
    title: "应用缓存",
    kind: EntryKind::Cache,
    risk: Risk::Safe,
    panels: STANDARD_AND_HEAVY,
    note: "应用自建的 Cache/Caches 目录；可重建",
    overrides: &[],
};

const USER_LOGS: TargetRow = TargetRow {
    id: "user-logs",
    title: "用户日志",
    kind: EntryKind::Log,
    risk: Risk::Safe,
    panels: EVERY_PANEL,
    note: "崩溃日志与诊断日志；系统不会自动回收，需要清理",
    overrides: &[],
};

const SAVED_STATE: TargetRow = TargetRow {
    id: "saved-state",
    title: "窗口恢复状态",
    kind: EntryKind::SavedState,
    risk: Risk::Caution,
    panels: STANDARD_AND_HEAVY,
    note: "应用窗口恢复状态；删除不影响应用本体，但下次启动会丢恢复窗口",
    overrides: &[],
};

const XCODE_DERIVED: TargetRow = TargetRow {
    id: "xcode-derived",
    title: "Xcode 派生数据",
    kind: EntryKind::DerivedData,
    risk: Risk::Safe,
    panels: STANDARD_AND_HEAVY,
    note: "构建产物与索引；删除后下次编译会重建（首次编译变慢）",
    overrides: &[],
};

const XCODE_ARCHIVES: TargetRow = TargetRow {
    id: "xcode-archives",
    title: "Xcode 归档",
    kind: EntryKind::Archive,
    risk: Risk::Caution,
    panels: HEAVY_ONLY,
    note: "归档产物与 dSYM；删除后已发布版本的符号文件无法再生成，只进强力洗",
    overrides: &[],
};

const IOS_DEVICE_SUPPORT: TargetRow = TargetRow {
    id: "ios-device-support",
    title: "iOS 设备支持",
    kind: EntryKind::DeviceSupport,
    risk: Risk::Caution,
    panels: HEAVY_ONLY,
    note: "真机调试的符号缓存；重新插设备会重建，代价是需要重新处理",
    overrides: &[],
};

const SIMULATOR_CACHES: TargetRow = TargetRow {
    id: "simulator-caches",
    title: "模拟器缓存",
    kind: EntryKind::Cache,
    risk: Risk::Caution,
    panels: STANDARD_AND_HEAVY,
    note: "模拟器运行时缓存；重建可能涉及下载运行时，因此不降为 Safe",
    overrides: &[],
};

const HOMEBREW_CACHE: TargetRow = TargetRow {
    id: "homebrew-cache",
    title: "Homebrew 缓存",
    kind: EntryKind::Cache,
    risk: Risk::Safe,
    panels: UNATTENDED_PANELS,
    note: "Homebrew 下载缓存；物理嵌套在 user-caches 内，由 planner 做嵌套去重",
    overrides: &[],
};

const PKG_MANAGER_CACHES: TargetRow = TargetRow {
    id: "pkg-manager-caches",
    title: "包管理器缓存",
    kind: EntryKind::Cache,
    risk: Risk::Safe,
    panels: UNATTENDED_PANELS,
    note: "可重新下载的包缓存（Cargo / npm / pnpm）",
    // `~/Library/pnpm/store` 是 pnpm 的全局内容寻址仓库（硬链接源头），
    // 与 `~/.cargo/registry/cache`、`~/.npm/_cacache` 这类纯下载缓存不同：
    // 移出后离线装不了包、且已装依赖的硬链接共享块不会因此释放。
    overrides: &[("store", Risk::Caution)],
};

const TRASH: TargetRow = TargetRow {
    id: "trash",
    title: "废纸篓",
    kind: EntryKind::Trash,
    risk: Risk::High,
    panels: NO_PANEL,
    note: "废纸篓内容属于用户数据，M1 永不扫描、不处理",
    overrides: &[],
};

/// 构建 M1 的目标表。
///
/// `app-support-caches` 依赖 `home` 下实际存在的一级子目录，其余目标即使路径不存在
/// 也会产出 spec（保留 id 的稳定语义，由 walker 返回空结果）。
///
/// 返回顺序就是扫描顺序：时间预算按这个顺序分配，`Plan.findings` 也按这个顺序分组。
#[must_use]
pub fn targets_for(home: &Path) -> Vec<TargetSpec> {
    let library = |sub: &str| library_subpath(home, sub);

    let mut targets = vec![USER_CACHES.at(library("Caches"))];
    targets.extend(
        app_support_cache_dirs(home)
            .into_iter()
            .map(|dir| APP_SUPPORT_CACHES.at(dir)),
    );
    targets.extend([
        USER_LOGS.at(library("Logs")),
        SAVED_STATE.at(library("Saved Application State")),
        XCODE_DERIVED.at(library("Developer/Xcode/DerivedData")),
        XCODE_ARCHIVES.at(library("Developer/Xcode/Archives")),
        IOS_DEVICE_SUPPORT.at(library("Developer/Xcode/iOS DeviceSupport")),
        SIMULATOR_CACHES.at(library("Developer/CoreSimulator/Caches")),
        HOMEBREW_CACHE.at(library("Caches/Homebrew")),
    ]);
    targets.extend(
        pkg_manager_cache_paths(home)
            .into_iter()
            .map(|path| PKG_MANAGER_CACHES.at(path)),
    );
    targets.push(TRASH.at(home.join(".Trash")));
    targets
}

/// `~/Library/Application Support` 下名为 `Cache` / `Caches` 的一级子目录，按路径排序。
///
/// 只取缓存目录本身，绝不整目录扫描 `Application Support`（那里有应用配置与本地数据库）。
/// 名字匹配按 ASCII 大小写不敏感（macOS 默认文件系统大小写不敏感）。
fn app_support_cache_dirs(home: &Path) -> Vec<PathBuf> {
    let Ok(entries) = std::fs::read_dir(library_subpath(home, "Application Support")) else {
        return Vec::new();
    };
    let mut dirs: Vec<PathBuf> = entries
        .flatten()
        .filter(|entry| entry.file_type().is_ok_and(|kind| kind.is_dir()))
        .filter(|entry| {
            entry.file_name().to_str().is_some_and(|name| {
                name.eq_ignore_ascii_case("cache") || name.eq_ignore_ascii_case("caches")
            })
        })
        .map(|entry| entry.path())
        .collect();
    dirs.sort();
    dirs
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
        // 它的展开行为由集成测试的 fixture 覆盖。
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
