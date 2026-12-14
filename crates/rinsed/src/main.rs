//! `rinsed`：按需拉起的用户级定时只读扫描入口。

use std::path::PathBuf;
use std::process::ExitCode;

use clap::Parser;
use rinse_engine::{ScheduledScanOutcome, current_home, run_scheduled_scan};

#[derive(Debug, Parser)]
#[command(name = "rinsed", about = "Rinse 定时只读扫描")]
struct Args {
    /// 只执行一次后退出（默认行为）。
    #[arg(long)]
    once: bool,
    /// 忽略配置中的 enabled=false 强制执行一次。
    #[arg(long)]
    force: bool,
    /// 覆盖 HOME，用于隔离测试。
    #[arg(long)]
    home: Option<PathBuf>,
}

fn main() -> ExitCode {
    let args = Args::parse();
    let home = args.home.unwrap_or_else(current_home);
    match run_scheduled_scan(&home, args.force) {
        Ok(ScheduledScanOutcome::Disabled) | Ok(ScheduledScanOutcome::AlreadyRunning) => {
            ExitCode::SUCCESS
        }
        Ok(ScheduledScanOutcome::Completed(_)) => ExitCode::SUCCESS,
        Err(error) => {
            report_error(&error);
            ExitCode::FAILURE
        }
    }
}

#[expect(clippy::print_stderr, reason = "命令行入口需要向 stderr 报告严重错误")]
fn report_error(error: &dyn std::fmt::Display) {
    eprintln!("rinsed: {error}");
}

#[cfg(test)]
mod tests {
    use clap::Parser;

    use super::Args;

    #[test]
    fn accepts_once_force_and_home() {
        let args = Args::try_parse_from(["rinsed", "--once", "--force", "--home", "/tmp/x"])
            .expect("parse");
        assert!(args.once);
        assert!(args.force);
        assert_eq!(args.home.expect("home"), std::path::Path::new("/tmp/x"));
    }
}
