//! `rinse scan` 与 `rinse plan` 的人类可读输出。

use rinse_core::text::{format_bytes, format_megabytes, panel_label};
use rinse_core::{Plan, operations};

use crate::labels::{
    age_label, chosen_by_label, kind_label, pad_to_columns, reclaimable_summary, risk_label,
    walker_label,
};

/// 逐条列出的告警条数上限；其余只报数量，完整内容在 `--json` 里。
const MAX_LISTED_WARNINGS: usize = 5;

/// 逐条列出的未入选项条数上限。
const MAX_LISTED_SKIPPED: usize = 10;

/// 候选项列表里「大小」列的宽度：右对齐，容得下 `99999.9 MB`。
const SIZE_COLUMN_WIDTH: usize = 10;

/// 「风险」列的显示宽度：容得下最长的「高风险」。
const RISK_COLUMNS: usize = 6;

/// 「最近变动」列的显示宽度：容得下「999 天前」与「时间未知」。
const AGE_COLUMNS: usize = 8;

/// `rinse scan`：扫描概况 + 按大小降序的候选项。
pub fn print_scan(plan: &Plan) {
    print_panel(plan);
    print_scan_stats(plan);
    print_incompleteness(plan);
    println!("合计可回收：{}", reclaimable_summary(plan));
    println!();

    if plan.findings.is_empty() {
        println!("没有发现可回收的候选项。");
        print_warnings(plan);
        return;
    }

    let mut findings: Vec<_> = plan.findings.iter().collect();
    findings.sort_by(|left, right| {
        right
            .bytes
            .cmp(&left.bytes)
            .then_with(|| left.path.cmp(&right.path))
    });
    println!("候选项（{} 个，按大小降序）：", findings.len());
    for finding in findings {
        println!(
            "  {:>SIZE_COLUMN_WIDTH$}  {}  {}  {}  （{} · {}）",
            format_megabytes(finding.bytes),
            pad_to_columns(risk_label(finding.risk), RISK_COLUMNS),
            pad_to_columns(&age_label(finding.age_days), AGE_COLUMNS),
            finding.path.display(),
            kind_label(finding.kind),
            finding.note
        );
    }
    print_warnings(plan);
}

/// `rinse plan`：选档留痕 + 将执行的操作预览 + 未入选项与原因。
pub fn print_plan(plan: &Plan) {
    print_panel(plan);
    print_dispatch(plan);
    print_scan_stats(plan);
    println!(
        "候选 {} 个 ｜ 入选 {} 个 ｜ 跳过 {} 个",
        plan.findings.len(),
        plan.selected.len(),
        plan.skipped.len()
    );
    println!("可回收：{}", reclaimable_summary(plan));
    println!();

    let operations = operations(plan);
    println!("将执行的操作（M1 仅预览，不写盘）：");
    if operations.is_empty() {
        println!("  （没有入选的项）");
    }
    for operation in &operations {
        println!(
            "  - {}（{}）",
            operation.description,
            format_bytes(operation.bytes)
        );
    }

    print_warnings(plan);
    print_skipped(plan);
}

fn print_panel(plan: &Plan) {
    println!("面板：{}（{}）", panel_label(plan.panel), plan.panel.id());
}

fn print_dispatch(plan: &Plan) {
    let dispatch = &plan.dispatch;
    println!(
        "选档：chosen_by = {}（{}）",
        dispatch.chosen_by.id(),
        chosen_by_label(dispatch.chosen_by)
    );
    println!("选档理由：");
    for reason in &dispatch.reasons {
        println!("  - {reason}");
    }
    println!(
        "阈值：最小 {} ｜ 未变动 ≥ {} 天",
        format_bytes(dispatch.min_bytes),
        dispatch.min_age_days
    );
}

fn print_scan_stats(plan: &Plan) {
    println!(
        "扫描：遍历器 {}，耗时 {} ms，文件 {} 个，目录 {} 个",
        walker_label(plan.scan.walker),
        plan.scan.elapsed_ms,
        plan.scan.files,
        plan.scan.dirs
    );
}

/// 扫描不完整时单独提示一行原因。
fn print_incompleteness(plan: &Plan) {
    let unreadable = plan.scan.unreadable_dirs;
    let mut causes = Vec::new();
    if unreadable > 0 {
        causes.push(format!("{unreadable} 个目录不可读"));
    }
    if plan.scan.partial {
        causes.push("已按时间预算提前收尾".to_owned());
    }
    if !causes.is_empty() {
        println!("  ⚠ 本次扫描不完整：{}", causes.join("；"));
    }
}

fn print_warnings(plan: &Plan) {
    let warnings = &plan.scan.warnings;
    if warnings.is_empty() {
        return;
    }
    println!();
    println!("警告（{} 条）：", warnings.len());
    for warning in warnings.iter().take(MAX_LISTED_WARNINGS) {
        println!("  - {warning}");
    }
    print_omitted(warnings.len(), MAX_LISTED_WARNINGS, "条");
}

fn print_skipped(plan: &Plan) {
    if plan.skipped.is_empty() {
        return;
    }
    println!();
    println!("未入选（{} 项）：", plan.skipped.len());
    for note in plan.skipped.iter().take(MAX_LISTED_SKIPPED) {
        println!("  - {}：{}", note.path.display(), note.reason);
    }
    print_omitted(plan.skipped.len(), MAX_LISTED_SKIPPED, "项");
}

/// 列表被截断时，说明还有多少没列出来、去哪里看全部。
fn print_omitted(total: usize, listed: usize, unit: &str) {
    if total > listed {
        println!("  ……其余 {} {unit}省略（--json 查看全部）", total - listed);
    }
}
