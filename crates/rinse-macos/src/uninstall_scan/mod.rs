//! 软件卸载的只读发现引擎：应用信号、目录矩阵、pkg 回执与置信度分级。
//!
//! 阶段 1 只产出计划，不做任何写盘；执行域在后续阶段接入。

mod fsutil;
mod matching;
mod orphans;
mod orphans_whitelist;
mod process_match;
mod roots;
mod scan;

use std::path::Path;

use rinse_core::UninstallPlanReport;

pub use orphans::scan_orphans;
pub use roots::{CategoryRoot, UninstallRoots};

use crate::PlatformError;

/// 扫描一个 `.app` 的彻底卸载计划。
///
/// `roots` 允许测试注入临时目录；生产调用使用 [`UninstallRoots::defaults`]。
pub fn scan_app_uninstall(
    app_path: &Path,
    home: &Path,
    roots: &UninstallRoots,
) -> Result<UninstallPlanReport, PlatformError> {
    scan::scan_app(app_path, home, roots)
}
