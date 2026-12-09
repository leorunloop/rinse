//! `rinse` 命令行入口：五个只读子命令。
//!
//! 分工：
//!
//! - 参数声明（clap）在 [`args`]；
//! - 子命令的流程在 [`commands`]：调用 `rinse-engine` 的用例，再决定输出 JSON 还是文本；
//! - 文本排版在 [`render`]，中文标签在 [`labels`]。
//!
//! 退出码：`0` 正常；`2` 参数非法（clap 负责）；其余错误以 stderr 文本 + `1` 返回。
//!
//! 边界：这个二进制只读——没有 `apply` 子命令，也不调用写路径用例。写路径（移入废纸篓、
//! journal 回滚、卸载）只由桌面端经 C ABI 触发，因此这里的代码不会删除或移动任何文件。

#![expect(
    clippy::print_stdout,
    clippy::print_stderr,
    reason = "命令行程序的产出就是 stdout 上的结果与 stderr 上的错误"
)]

mod args;
mod commands;
mod labels;
mod render;

use std::process::ExitCode;

use clap::Parser;

use crate::args::{Cli, Command};

fn main() -> ExitCode {
    let cli = Cli::parse();
    let result = match &cli.command {
        Command::Status(args) => commands::status(args),
        Command::Scan(args) => commands::scan(args),
        Command::Plan(args) => commands::plan(args),
        Command::Spin(args) => commands::spin(args),
        Command::Drain(args) => commands::drain(args),
    };
    match result {
        Ok(()) => ExitCode::SUCCESS,
        Err(err) => {
            // `{:#}` 把整条错误链写在一行：「做什么失败：底层原因」。
            eprintln!("rinse: {err:#}");
            ExitCode::FAILURE
        }
    }
}
