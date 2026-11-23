//! 命令行参数的声明（clap）。
//!
//! 非法取值由 clap 报错并以退出码 2 结束（例如 `--panel turbo`）；这里只声明参数，
//! 并把合法取值翻译成用例层的类型。字段上的文档注释就是 `--help` 里的说明。

use std::path::PathBuf;

use clap::{ArgGroup, Args, Parser, Subcommand, ValueEnum};
use rinse_engine::{PanelChoice, UninstallTarget, WalkerChoice};

#[derive(Debug, Parser)]
#[command(
    name = "rinse",
    version,
    about = "Rinse：macOS 清理工具（M1 只读扫描，零写盘）",
    arg_required_else_help = true
)]
pub struct Cli {
    #[command(subcommand)]
    pub command: Command,
}

#[derive(Debug, Subcommand)]
pub enum Command {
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
pub struct StatusArgs {
    /// 输出 JSON（英文键，schema_version = 2）
    #[arg(long)]
    pub json: bool,
    /// 跳过 CPU 采样：输出里的 cpu 为 null，命令不阻塞
    #[arg(long)]
    pub no_cpu: bool,
    /// CPU 采样窗口（毫秒）；要求 ≥ 500，太短会报错而不是给出假精度
    #[arg(long, value_name = "MS", default_value_t = 1000)]
    pub cpu_window_ms: u64,
}

#[derive(Debug, Args)]
pub struct ScanArgs {
    /// 面板：quick（快洗）/ standard（标准洗）/ heavy（强力洗）/ delicate（轻柔洗）/ auto（自动）
    ///
    /// 省略等价于 auto：由规则依据磁盘可用率与内核内存压力选档。
    #[arg(long, value_enum, default_value_t = PanelArg::Auto)]
    pub panel: PanelArg,
    /// 遍历实现：fast = getattrlistbulk 快路径；portable = walkdir 对照实现
    #[arg(long, value_enum, default_value_t = WalkerArg::Fast)]
    pub walker: WalkerArg,
    /// 每 200 ms 向 stderr 打一行扫描进度
    #[arg(long)]
    pub progress: bool,
    /// 整次扫描的总预算（秒）：按已用时间为各目标递减分配剩余额度，
    /// 用尽即停止后续目标并标记 partial
    #[arg(long, value_name = "N")]
    pub max_seconds: Option<u64>,
    /// 输出 Plan JSON（与 C ABI 的响应同一份契约）
    #[arg(long)]
    pub json: bool,
}

#[derive(Debug, Args)]
pub struct PlanArgs {
    /// 面板：quick / standard / heavy / delicate / auto；省略等价于 auto
    #[arg(long, value_enum, default_value_t = PanelArg::Auto)]
    pub panel: PanelArg,
    /// 输出 Plan JSON
    #[arg(long)]
    pub json: bool,
}

#[derive(Debug, Args)]
#[command(group(
    ArgGroup::new("target")
        .required(true)
        .args(["bundle_id", "app"])
))]
pub struct SpinArgs {
    /// 用 bundle id 精确匹配残留位置（例如 com.apple.Safari）
    #[arg(long, value_name = "ID")]
    pub bundle_id: Option<String>,
    /// 用 .app 路径读取 Info.plist（例如 /Applications/Xcode.app）
    #[arg(long, value_name = "PATH")]
    pub app: Option<PathBuf>,
    /// 输出 UninstallReport JSON
    #[arg(long)]
    pub json: bool,
}

impl SpinArgs {
    /// 要查的应用。参数组保证两个选项恰好给了一个；万一都没给则返回 `None`。
    pub fn target(&self) -> Option<UninstallTarget<'_>> {
        match (&self.bundle_id, &self.app) {
            (Some(bundle_id), _) => Some(UninstallTarget::BundleId(bundle_id)),
            (None, Some(app)) => Some(UninstallTarget::App(app)),
            (None, None) => None,
        }
    }
}

#[derive(Debug, Args)]
pub struct DrainArgs {
    /// 输出 MemoryReport JSON
    #[arg(long)]
    pub json: bool,
}

/// `--panel` 的取值：四个档位 + `auto`。
#[derive(Debug, Clone, Copy, PartialEq, Eq, ValueEnum)]
pub enum PanelArg {
    /// 快洗：只碰缓存与日志，秒级收工
    Quick,
    /// 标准洗：默认档，安全类型全覆盖
    Standard,
    /// 强力洗：深度清理，谨慎项需 ≥30 天未变动
    Heavy,
    /// 轻柔洗：只碰确定安全项，逐项人工确认（M2 的交互差异）
    Delicate,
    /// 自动：依据磁盘/内存状态按规则选档
    Auto,
}

impl From<PanelArg> for PanelChoice {
    fn from(arg: PanelArg) -> Self {
        match arg {
            PanelArg::Quick => Self::Quick,
            PanelArg::Standard => Self::Standard,
            PanelArg::Heavy => Self::Heavy,
            PanelArg::Delicate => Self::Delicate,
            PanelArg::Auto => Self::Auto,
        }
    }
}

/// `--walker` 的取值。
#[derive(Debug, Clone, Copy, PartialEq, Eq, ValueEnum)]
pub enum WalkerArg {
    /// getattrlistbulk 快路径（默认）
    Fast,
    /// walkdir 参考实现：用于对照与兼容排查
    Portable,
}

impl From<WalkerArg> for WalkerChoice {
    fn from(arg: WalkerArg) -> Self {
        match arg {
            WalkerArg::Fast => Self::Fast,
            WalkerArg::Portable => Self::Portable,
        }
    }
}
