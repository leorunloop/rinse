//! 五个只读子命令：解析好的参数 → 调用用例 → 输出。
//!
//! 每个命令都是同一个形状：取报告，`--json` 就原样序列化，否则交给 [`render`] 排版。
//! 这里不做任何业务判断，也没有删除、移动、写入文件的代码路径。

use std::time::Duration;

use anyhow::{Context, Result, bail};
use rinse_engine::{MIN_CPU_WINDOW, ScanRequest};
use serde::Serialize;

use crate::args::{DrainArgs, PlanArgs, ScanArgs, SpinArgs, StatusArgs};
use crate::render;

/// `rinse status`：磁盘、内存、CPU、FDA 状态。
pub fn status(args: &StatusArgs) -> Result<()> {
    let home = rinse_engine::current_home();
    // CPU 使用率要由前后两次读数求差，所以默认会阻塞一个采样窗口；
    // `--no-cpu` 走瞬时读数，cpu 给 null 而不是编造 0%。
    let report = if args.no_cpu {
        rinse_engine::status(&home)
    } else {
        let window = Duration::from_millis(args.cpu_window_ms);
        // 用例层同样会拒绝过短的窗口；这里先拦下来，是为了给出带选项名的可操作提示。
        if window < MIN_CPU_WINDOW {
            bail!(
                "CPU 采样窗口 {} ms 太短（最少 {} ms）：可调大 --cpu-window-ms，或用 --no-cpu 跳过采样",
                args.cpu_window_ms,
                MIN_CPU_WINDOW.as_millis()
            );
        }
        rinse_engine::status_with_cpu(&home, window)
    }
    .context("读取系统状态失败")?;
    emit(&report, args.json, render::print_status)
}

/// `rinse scan`：按面板扫描并列出候选项。
pub fn scan(args: &ScanArgs) -> Result<()> {
    let request = ScanRequest {
        panel: args.panel.into(),
        walker: args.walker.into(),
        max_seconds: args.max_seconds,
        progress: args.progress,
        ..ScanRequest::new(rinse_engine::current_home())
    };
    let plan = rinse_engine::plan_scan(&request)?;
    emit(&plan, args.json, render::print_scan)
}

/// `rinse plan`：扫描 + 裁定，预览选档理由与将执行的操作。
pub fn plan(args: &PlanArgs) -> Result<()> {
    let request = ScanRequest {
        panel: args.panel.into(),
        ..ScanRequest::new(rinse_engine::current_home())
    };
    let plan = rinse_engine::plan_scan(&request)?;
    emit(&plan, args.json, render::print_plan)
}

/// `rinse spin`：bundle 信息 + 卸载残留候选（只发现，不删除）。
pub fn spin(args: &SpinArgs) -> Result<()> {
    let Some(target) = args.target() else {
        bail!("必须提供 --bundle-id 或 --app");
    };
    let report = rinse_engine::uninstall_report(target, &rinse_engine::current_home())
        .context("读取应用信息失败")?;
    emit(&report, args.json, render::print_uninstall)
}

/// `rinse drain`：内存与 swap 报告。**只报告，不释放。**
pub fn drain(args: &DrainArgs) -> Result<()> {
    let report = rinse_engine::memory_report().context("读取内存状态失败")?;
    emit(&report, args.json, render::print_memory_report)
}

/// 输出一份报告：`--json` 时是缩进的 JSON，否则交给 `print_human` 排版。
fn emit<T: Serialize>(report: &T, as_json: bool, print_human: impl FnOnce(&T)) -> Result<()> {
    if as_json {
        let json = serde_json::to_string_pretty(report).context("序列化 JSON 失败")?;
        println!("{json}");
    } else {
        print_human(report);
    }
    Ok(())
}
