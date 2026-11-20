//! 五个只读子命令的实现。
//!
//! M1 的每一个分支都只读：没有删除、移动、写入文件的代码路径。
//! `plan` / `scan` 只走 `scan → build → operations` 三步，`operations` 是纯映射。

use std::path::Path;

use anyhow::{Context, Result, anyhow, bail};
use rinse_ai::{DispatchPolicy, HeuristicPolicy};
use rinse_core::{
    DispatchTrace, FdaState, Finding, MIB, MemoryReport, Panel, Plan, PlanConfig, StatusReport,
    UninstallCandidate, UninstallReport, WalkOptions, Walker, build, operations,
    scan as scan_targets,
};
use rinse_macos::{
    fast_walk::FastWalker, paths, portable_walk::PortableWalker, stats, targets, uninstall,
};
use serde::Serialize;

use crate::cli::{PanelArg, WalkerArg};
use crate::human;
use crate::{DrainArgs, PlanArgs, ScanArgs, SpinArgs, StatusArgs};

/// `rinse status`：磁盘、内存、FDA 状态。
pub fn status(args: StatusArgs) -> Result<()> {
    let home = paths::home();
    let report = stats::status_for(&home).map_err(|err| anyhow!("读取系统状态失败：{err}"))?;
    if args.json {
        return print_json(&report);
    }
    print_status_human(&report);
    Ok(())
}

/// `rinse scan`：按面板扫描并列出候选项。
pub fn scan(args: ScanArgs) -> Result<()> {
    let plan = prepare_plan(args.panel, args.walker, args.progress, args.max_seconds)?;
    if args.json {
        return print_json(&plan);
    }
    print_scan_human(&plan);
    Ok(())
}

/// `rinse plan`：扫描 + 裁定，预览 dispatch 与将执行的操作。
pub fn plan(args: PlanArgs) -> Result<()> {
    let plan = prepare_plan(args.panel, WalkerArg::Fast, false, None)?;
    if args.json {
        return print_json(&plan);
    }
    print_plan_human(&plan);
    Ok(())
}

/// `rinse spin`：bundle 信息 + 卸载残留候选（只发现，不删除）。
pub fn spin(args: SpinArgs) -> Result<()> {
    let home = paths::home();
    let report = match (args.bundle_id.as_deref(), args.app.as_deref()) {
        (Some(bundle_id), _) => uninstall::uninstall_report_for_id(bundle_id, &home),
        (None, Some(app)) => uninstall::uninstall_report_for_app(app, &home)
            .map_err(|err| anyhow!("读取应用信息失败（{}）：{err}", app.display()))?,
        (None, None) => bail!("必须提供 --bundle-id 或 --app"),
    };
    if args.json {
        return print_json(&report);
    }
    print_spin_human(&report);
    Ok(())
}

/// `rinse drain`：内存与 swap 报告。**只报告，不释放。**
pub fn drain(args: DrainArgs) -> Result<()> {
    let report = stats::memory_report().map_err(|err| anyhow!("读取内存状态失败：{err}"))?;
    if args.json {
        return print_json(&report);
    }
    print_drain_human(&report);
    Ok(())
}

/// 扫描 + 裁定，产出 `Plan`。`scan` 与 `plan` 共用这一条路径。
fn prepare_plan(
    panel_arg: PanelArg,
    walker_arg: WalkerArg,
    progress: bool,
    max_seconds: Option<u64>,
) -> Result<Plan> {
    let home = paths::home();
    let (panel, dispatch) = resolve_dispatch(panel_arg, &home);
    let walker: Box<dyn Walker> = match walker_arg {
        WalkerArg::Fast => Box::new(FastWalker::new(progress)),
        // 平台层冻结签名给的是 `PortableWalker::default()`；它当前是 unit struct，
        // clippy 会建议直接写 `PortableWalker`，但这里以契约为准。
        #[allow(clippy::default_constructed_unit_structs)]
        WalkerArg::Portable => Box::new(PortableWalker::default()),
    };
    let options = WalkOptions {
        max_seconds,
        progress,
        ..WalkOptions::default()
    };

    let targets = targets::targets_for(&home);
    let outcome = scan_targets(&targets, walker.as_ref(), panel, &options);
    Ok(build(
        &home,
        outcome.findings,
        &PlanConfig::for_panel(panel),
        dispatch,
        outcome.stats,
    ))
}

/// 面板 + 决策留痕：显式档位记 `user`；`auto` 由 `HeuristicPolicy` 选档并记 `auto`。
fn resolve_dispatch(panel_arg: PanelArg, home: &Path) -> (Panel, DispatchTrace) {
    if let Some(panel) = panel_arg.explicit() {
        return (panel, user_trace(panel));
    }
    match stats::status_for(home) {
        Ok(status) => {
            let decision = HeuristicPolicy.decide(&status.disk, &status.memory);
            let trace = DispatchTrace {
                chosen_by: "auto".to_owned(),
                panel: decision.panel,
                min_bytes: decision.min_bytes,
                min_age_days: decision.min_age_days,
                reasons: decision.reasons,
            };
            (decision.panel, trace)
        }
        Err(err) => {
            eprintln!("rinse: 无法读取系统状态（{err}），退回标准洗");
            (Panel::Standard, fallback_trace())
        }
    }
}

/// 用户显式指定档位的留痕。
fn user_trace(panel: Panel) -> DispatchTrace {
    let config = PlanConfig::for_panel(panel);
    DispatchTrace {
        chosen_by: "user".to_owned(),
        panel,
        min_bytes: config.min_bytes,
        min_age_days: config.min_age_days,
        reasons: vec!["用户指定档位".to_owned()],
    }
}

/// `auto` 选档失败时的保守退路：标准洗。
fn fallback_trace() -> DispatchTrace {
    let config = PlanConfig::for_panel(Panel::Standard);
    DispatchTrace {
        chosen_by: "auto".to_owned(),
        panel: Panel::Standard,
        min_bytes: config.min_bytes,
        min_age_days: config.min_age_days,
        reasons: vec!["无法读取系统状态，退回标准洗".to_owned()],
    }
}

fn print_json<T: Serialize>(value: &T) -> Result<()> {
    let json = serde_json::to_string_pretty(value).context("序列化 JSON 失败")?;
    println!("{json}");
    Ok(())
}

fn print_status_human(report: &StatusReport) {
    println!("Rinse 状态");
    println!("  扫描根：{}", report.home.display());
    println!();
    println!("磁盘");
    println!("  卷：{}", report.disk.volume);
    println!("  总量：{}", human::bytes_human(report.disk.total_bytes));
    println!(
        "  可用：{}（{} 空闲）",
        human::bytes_human(report.disk.free_bytes),
        human::percent(report.disk.free_percent())
    );
    println!();
    println!("内存");
    println!(
        "  物理内存：{}",
        human::bytes_human(report.memory.total_bytes)
    );
    println!(
        "  空闲率：{}（压力：{}）",
        human::percent(report.memory.free_percent),
        human::pressure_zh(report.memory.pressure)
    );
    println!(
        "  swap：{} 已用 / {} 总量（{}）",
        human::bytes_human(report.memory.swap_used_bytes),
        human::bytes_human(report.memory.swap_total_bytes),
        human::percent(report.memory.swap_used_percent())
    );
    println!();
    println!("完全磁盘访问：{}", human::fda_zh(report.full_disk_access));
    match report.full_disk_access {
        FdaState::Denied => println!(
            "  ⚠ 未开启完全磁盘访问，部分目录不可读（例如 ~/Library/Mail）；这些目录会记入不可读目录，扫描结果标注为不完整。"
        ),
        FdaState::Unknown => {
            println!("  （两个探测路径都不存在，无法判断；扫描结果可能不完整。）");
        }
        FdaState::Granted => {}
    }
}

fn print_scan_human(plan: &Plan) {
    println!("面板：{}（{}）", plan.panel.display_zh(), plan.panel.id());
    println!(
        "扫描：遍历器 {}，耗时 {} ms，文件 {} 个，目录 {} 个",
        human::walker_zh(plan.scan.walker),
        plan.scan.elapsed_ms,
        plan.scan.files,
        plan.scan.dirs
    );
    let unreadable = plan.scan.unreadable_dirs;
    if plan.scan.partial || unreadable > 0 {
        let mut causes = Vec::new();
        if unreadable > 0 {
            causes.push(format!("{unreadable} 个目录不可读"));
        }
        if plan.scan.partial {
            causes.push("已按时间预算提前收尾".to_owned());
        }
        println!("  ⚠ 本次扫描不完整：{}", causes.join("；"));
    }
    println!("合计可回收：{}", human::reclaimable(plan));
    println!();

    if plan.findings.is_empty() {
        println!("没有发现可回收的候选项。");
        print_warnings(plan);
        return;
    }

    let mut findings: Vec<&Finding> = plan.findings.iter().collect();
    findings.sort_by(|left, right| {
        right
            .bytes
            .cmp(&left.bytes)
            .then_with(|| left.path.cmp(&right.path))
    });
    println!("候选项（{} 个，按大小降序）：", findings.len());
    for finding in findings {
        println!(
            "  {:>10}  {:<4}  {:<7}  {}  （{} · {}）",
            human::mib(finding.bytes),
            human::risk_zh(finding.risk),
            human::age_zh(finding.age_days),
            finding.path.display(),
            human::kind_zh(finding.kind),
            finding.note
        );
    }
    print_warnings(plan);
}

fn print_warnings(plan: &Plan) {
    if plan.scan.warnings.is_empty() {
        return;
    }
    println!();
    println!("警告（{} 条）：", plan.scan.warnings.len());
    for warning in plan.scan.warnings.iter().take(5) {
        println!("  - {warning}");
    }
    if plan.scan.warnings.len() > 5 {
        println!(
            "  ……其余 {} 条省略（--json 查看全部）",
            plan.scan.warnings.len() - 5
        );
    }
}

fn print_plan_human(plan: &Plan) {
    println!("面板：{}（{}）", plan.panel.display_zh(), plan.panel.id());
    println!(
        "选档：chosen_by = {}（{}）",
        plan.dispatch.chosen_by,
        human::chosen_by_zh(&plan.dispatch.chosen_by)
    );
    println!("选档理由：");
    for reason in &plan.dispatch.reasons {
        println!("  - {reason}");
    }
    println!(
        "阈值：最小 {} MiB ｜ 未变动 ≥ {} 天",
        plan.dispatch.min_bytes / MIB,
        plan.dispatch.min_age_days
    );
    println!(
        "扫描：遍历器 {}，耗时 {} ms，文件 {} 个，目录 {} 个",
        human::walker_zh(plan.scan.walker),
        plan.scan.elapsed_ms,
        plan.scan.files,
        plan.scan.dirs
    );
    println!(
        "候选 {} 个 ｜ 入选 {} 个 ｜ 跳过 {} 个",
        plan.findings.len(),
        plan.selected.len(),
        plan.skipped.len()
    );
    println!("可回收：{}", human::reclaimable(plan));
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
            human::bytes_human(operation.bytes)
        );
    }

    print_warnings(plan);

    if !plan.skipped.is_empty() {
        println!();
        println!("未入选（{} 项）：", plan.skipped.len());
        for note in plan.skipped.iter().take(10) {
            println!("  - {}：{}", note.path.display(), note.reason);
        }
        if plan.skipped.len() > 10 {
            println!(
                "  ……其余 {} 项省略（--json 查看全部）",
                plan.skipped.len() - 10
            );
        }
    }
}

fn print_spin_human(report: &UninstallReport) {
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
    let mut candidates: Vec<&UninstallCandidate> = report.candidates.iter().collect();
    candidates.sort_by(|left, right| {
        right
            .bytes
            .cmp(&left.bytes)
            .then_with(|| left.path.cmp(&right.path))
    });
    for candidate in candidates {
        println!(
            "  {:>10}  {:<12}  {}",
            human::bytes_human(candidate.bytes),
            human::category_zh(&candidate.category),
            candidate.path.display()
        );
    }
    println!();
    println!("合计：{}", human::bytes_human(report.total_bytes));
    println!();
    println!("说明：");
    for note in &report.notes {
        println!("  - {note}");
    }
}

fn print_drain_human(report: &MemoryReport) {
    println!("内存与 swap（只报告，不执行释放）");
    println!(
        "  物理内存：{}",
        human::bytes_human(report.memory.total_bytes)
    );
    println!(
        "  空闲率：{}（压力：{}）",
        human::percent(report.memory.free_percent),
        human::pressure_zh(report.memory.pressure)
    );
    println!(
        "  swap：{} 已用 / {} 总量（{}）",
        human::bytes_human(report.memory.swap_used_bytes),
        human::bytes_human(report.memory.swap_total_bytes),
        human::percent(report.memory.swap_used_percent())
    );
    println!();
    println!("说明：");
    for note in &report.notes {
        println!("  - {note}");
    }
}
