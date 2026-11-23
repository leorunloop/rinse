//! `rinse spin` 的人类可读输出。

use rinse_core::UninstallReport;
use rinse_core::text::format_bytes;

use super::print_bulleted;
use crate::labels::{pad_to_columns, residue_category_label};

/// 「大小」列的宽度：右对齐，容得下 `999.9 MB`。
const SIZE_COLUMN_WIDTH: usize = 10;

/// 「类别」列的显示宽度：容得下最长的「窗口恢复状态」。
const CATEGORY_COLUMNS: usize = 12;

/// `rinse spin`：应用信息 + 按大小降序的残留候选。
pub fn print_uninstall(report: &UninstallReport) {
    let name = report.bundle_name.as_deref().unwrap_or(&report.bundle_id);
    println!("应用：{name}");
    println!("  bundle id：{}", report.bundle_id);
    if let Some(version) = &report.bundle_version {
        println!("  版本：{version}");
    }
    if let Some(path) = &report.bundle_path {
        println!("  路径：{}", path.display());
    }
    println!();
    println!(
        "残留候选（{} 处；只做发现，不删除任何文件）：",
        report.candidates.len()
    );
    if report.candidates.is_empty() {
        println!("  （没有发现残留位置）");
    }
    let mut candidates: Vec<_> = report.candidates.iter().collect();
    candidates.sort_by(|left, right| {
        right
            .bytes
            .cmp(&left.bytes)
            .then_with(|| left.path.cmp(&right.path))
    });
    for candidate in candidates {
        println!(
            "  {:>SIZE_COLUMN_WIDTH$}  {}  {}",
            format_bytes(candidate.bytes),
            pad_to_columns(residue_category_label(candidate.category), CATEGORY_COLUMNS),
            candidate.path.display()
        );
    }
    println!();
    println!("合计：{}", format_bytes(report.total_bytes));
    println!();
    print_bulleted("说明：", &report.notes);
}
