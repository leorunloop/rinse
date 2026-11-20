//! 命令行的值类型：`--panel` 与 `--walker`。
//!
//! clap 的 `ValueEnum` 负责把非法取值变成退出码 2（例如 `--panel turbo`），
//! 这里只负责把合法取值翻译成 core 的类型。

use clap::ValueEnum;
use rinse_core::Panel;

/// `--panel` 的取值：四个档位 + `auto`。
#[derive(Debug, Clone, Copy, PartialEq, Eq, ValueEnum)]
pub enum PanelArg {
    /// 快洗：只碰缓存与日志，秒级收工
    Quick,
    /// 标准洗：默认档，安全类型全覆盖
    Standard,
    /// 强力洗：深度清理，候选需 ≥30 天未变动
    Heavy,
    /// 轻柔洗：只碰确定安全项，逐项人工确认（M2 的交互差异）
    Delicate,
    /// 自动：由 rinse-ai 的 HeuristicPolicy 依据磁盘/内存状态选档
    Auto,
}

impl PanelArg {
    /// 显式档位返回 `Some`；`auto` 返回 `None`，交给策略层决定。
    #[must_use]
    pub const fn explicit(self) -> Option<Panel> {
        match self {
            Self::Quick => Some(Panel::Quick),
            Self::Standard => Some(Panel::Standard),
            Self::Heavy => Some(Panel::Heavy),
            Self::Delicate => Some(Panel::Delicate),
            Self::Auto => None,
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
