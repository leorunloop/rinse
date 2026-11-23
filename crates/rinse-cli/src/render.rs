//! 人类可读输出：把报告排成中文文本。
//!
//! 这里只排版，不采集、不判断；每个函数对应一个子命令的非 `--json` 输出。

mod plan;
mod status;
mod uninstall;

pub use plan::{print_plan, print_scan};
pub use status::{print_memory_report, print_status};
pub use uninstall::print_uninstall;

/// 逐条打印一个带标题的清单；`items` 为空时不输出任何内容。
fn print_bulleted(title: &str, items: &[String]) {
    if items.is_empty() {
        return;
    }
    println!("{title}");
    for item in items {
        println!("  - {item}");
    }
}
