//! `rinse` 命令行入口：五个只读子命令，M1 零写盘。
//!
//! 分工：
//!
//! - 参数解析（clap）与退出码在本文件；
//! - 子命令实现在 [`commands`]；
//! - 中文人类输出的格式化在 [`human`]；
//! - `--panel` / `--walker` 的取值在 [`cli`]。
//!
//! 退出码：`0` 正常；`2` 参数非法（clap 负责）；其余错误以 stderr 文本 + `1` 返回。
//! 没有任何 `apply` 子命令，也没有删除/移动文件的代码路径。

mod cli;
mod commands;
mod human;

use std::path::PathBuf;
use std::process::ExitCode;

use clap::{ArgGroup, Args, Parser, Subcommand};

use cli::{PanelArg, WalkerArg};

#[derive(Debug, Parser)]
#[command(
    name = "rinse",
    version,
    about = "Rinse：macOS 清理工具（M1 只读扫描，零写盘）",
    arg_required_else_help = true
)]
struct Cli {
    #[command(subcommand)]
    command: Command,
}

#[derive(Debug, Subcommand)]
enum Command {
    /// 磁盘空间、内存与 swap、完全磁盘访问（FDA）状态
    Status(StatusArgs),
    /// 按面板扫描目标目录，列出候选项（只读）
    Scan(ScanArgs),
    /// 扫描 + 面板裁定，预览 dispatch.reasons 与将执行的操作（只读）
    Plan(PlanArgs),
    /// 卸载残留探测：bundle 信息 + 残留候选（只读，不删除）
    Spin(SpinArgs),
    /// 内存与 swap 报告（只报告，不释放）
    Drain(DrainArgs),
}

#[derive(Debug, Args)]
struct StatusArgs {
    /// 输出 JSON（英文键，schema_version = 2）
    #[arg(long)]
    json: bool,
    /// 跳过 CPU 采样：输出里的 cpu 为 null，命令不阻塞
    #[arg(long)]
    no_cpu: bool,
    /// CPU 采样窗口（毫秒）；平台层要求 ≥ 500，太短会报错而不是给出假精度
    #[arg(long, value_name = "MS", default_value_t = 1000)]
    cpu_window_ms: u64,
}

#[derive(Debug, Args)]
struct ScanArgs {
    /// 面板：quick（快洗）/ standard（标准洗）/ heavy（强力洗）/ delicate（轻柔洗）/ auto（自动）
    ///
    /// 省略等价于 auto：由 rinse-ai 依据磁盘可用率与内核内存压力选档。
    #[arg(long, value_enum, default_value_t = PanelArg::Auto)]
    panel: PanelArg,
    /// 遍历实现：fast = getattrlistbulk 快路径；portable = walkdir 对照实现
    #[arg(long, value_enum, default_value_t = WalkerArg::Fast)]
    walker: WalkerArg,
    /// 每 200 ms 向 stderr 打一行扫描进度
    #[arg(long)]
    progress: bool,
    /// 整次扫描的总预算（秒）：scanner 按已用时间为各目标递减分配剩余额度，
    /// 用尽即停止后续目标并标记 partial
    #[arg(long, value_name = "N")]
    max_seconds: Option<u64>,
    /// 输出 Plan JSON（与 FFI 的响应同一份契约）
    #[arg(long)]
    json: bool,
}

#[derive(Debug, Args)]
struct PlanArgs {
    /// 面板：quick / standard / heavy / delicate / auto；省略等价于 auto
    #[arg(long, value_enum, default_value_t = PanelArg::Auto)]
    panel: PanelArg,
    /// 输出 Plan JSON
    #[arg(long)]
    json: bool,
}

#[derive(Debug, Args)]
#[command(group(
    ArgGroup::new("target")
        .required(true)
        .args(["bundle_id", "app"])
))]
struct SpinArgs {
    /// 用 bundle id 精确匹配残留位置（例如 com.apple.Safari）
    #[arg(long, value_name = "ID")]
    bundle_id: Option<String>,
    /// 用 .app 路径读取 Info.plist（例如 /Applications/Xcode.app）
    #[arg(long, value_name = "PATH")]
    app: Option<PathBuf>,
    /// 输出 UninstallReport JSON
    #[arg(long)]
    json: bool,
}

#[derive(Debug, Args)]
struct DrainArgs {
    /// 输出 MemoryReport JSON
    #[arg(long)]
    json: bool,
}

fn main() -> ExitCode {
    let cli = Cli::parse();
    let result = match cli.command {
        Command::Status(args) => commands::status(args),
        Command::Scan(args) => commands::scan(args),
        Command::Plan(args) => commands::plan(args),
        Command::Spin(args) => commands::spin(args),
        Command::Drain(args) => commands::drain(args),
    };
    match result {
        Ok(()) => ExitCode::SUCCESS,
        Err(err) => {
            eprintln!("rinse: {err:#}");
            ExitCode::FAILURE
        }
    }
}
