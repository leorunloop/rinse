//! 平台无关的抽象：遍历器 trait、扫描目标描述、遍历结果。
//!
//! 热循环（macOS 的 `getattrlistbulk`）在 `rinse-macos`，但**契约**在这里，
//! 因此 `rinse-core` 的测试可以注入假遍历器，完全不碰真实磁盘。

use std::path::{Path, PathBuf};

use serde::{Deserialize, Serialize};

use crate::model::{EntryKind, Panel, Risk, TargetId, WalkerKind};

/// 一次遍历的参数。
#[derive(Debug, Clone, Default)]
pub struct WalkOptions {
    /// 最大递归深度；`None` 表示不限制。
    pub max_depth: Option<usize>,
    /// 时间预算（秒）。语义是**整次扫描**的总预算：`scanner::scan` 会为每个目标
    /// 递减分配剩余额度，用尽即停止后续目标并置 `partial`；单次 `walk` 收到的是
    /// 它自己的那一份剩余额度。`Some(0)` 表示不给任何时间，立即收尾。
    pub max_seconds: Option<u64>,
    /// 是否向 stderr 打进度。
    pub progress: bool,
}

/// 根目录下一级子项的汇总，用来给 UI 展示“哪几块最占地方”。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ChildSummary {
    /// 子项的绝对路径。
    pub path: PathBuf,
    /// 子项内的文件数（子项自身是文件时为 1）。
    pub files: u64,
    /// 子项的总字节数。
    pub bytes: u64,
    /// 子项内最早的修改时间（Unix 秒）。
    pub oldest_unix: Option<u64>,
    /// 子项内最晚的修改时间（Unix 秒）。
    pub newest_unix: Option<u64>,
}

/// 一次遍历的结果。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct WalkSummary {
    /// 遍历的根路径。
    pub root: PathBuf,
    /// 普通文件数；硬链接只计一次，符号链接不计。
    pub files: u64,
    /// 目录数，不含根自身。
    pub dirs: u64,
    /// 文件字节数之和。
    pub bytes: u64,
    /// 树内最早的修改时间（Unix 秒）。
    pub oldest_unix: Option<u64>,
    /// 树内最晚的修改时间（Unix 秒）。
    pub newest_unix: Option<u64>,
    /// 根目录下一级子项的汇总，按路径排序。
    pub children: Vec<ChildSummary>,
    /// 读不到的目录数。
    pub unreadable_dirs: u64,
    /// 给人看的告警；条数有上限，超出时最后一条是汇总。
    pub warnings: Vec<String>,
    /// 本次遍历耗时（毫秒）。
    pub elapsed_ms: u64,
    /// 产出这份结果的遍历实现。
    pub walker: WalkerKind,
    /// 因时间预算提前收尾时为 true，结果不完整。
    pub partial: bool,
}

impl WalkSummary {
    /// 目标不存在或不含任何数据时的空结果。
    #[must_use]
    pub fn empty(root: &Path, walker: WalkerKind) -> Self {
        Self {
            root: root.to_path_buf(),
            files: 0,
            dirs: 0,
            bytes: 0,
            oldest_unix: None,
            newest_unix: None,
            children: Vec::new(),
            unreadable_dirs: 0,
            warnings: Vec::new(),
            elapsed_ms: 0,
            walker,
            partial: false,
        }
    }
}

/// 一个扫描目标：路径 + 归类 + 风险 + 参与哪些面板。
#[derive(Debug, Clone)]
pub struct TargetSpec {
    /// 稳定标识。同一个 id 可以对应多条路径不同的 spec。
    pub id: TargetId,
    /// 给人看的名称。
    pub title: String,
    /// 这个目标下的候选项属于哪类垃圾。
    pub kind: EntryKind,
    /// 这个目标下的候选项的风险等级。
    pub risk: Risk,
    /// 要遍历的绝对路径。
    pub path: PathBuf,
    /// 空表示该目标不参与任何面板（例如 M1 的废纸篓）。
    pub panels: Vec<Panel>,
    /// 给人看的说明：这里放的是什么、删了有什么代价。
    pub note: String,
}

impl TargetSpec {
    /// 该目标是否参与指定面板。
    #[must_use]
    pub fn participates(&self, panel: Panel) -> bool {
        self.panels.contains(&panel)
    }
}

/// 遍历失败。
#[derive(Debug, thiserror::Error)]
pub enum WalkError {
    /// 根路径本身访问失败（权限、IO 错误）。
    #[error("无法访问 {path}: {source}")]
    Io {
        /// 出错的路径。
        path: PathBuf,
        /// 底层 IO 错误。
        #[source]
        source: std::io::Error,
    },
}

/// 遍历器：把一棵目录树汇总成 [`WalkSummary`]。
///
/// 实现必须遵守：不跟随符号链接、硬链接只计一次、跨设备停止、只读。
pub trait Walker {
    /// 遍历 `root`。
    ///
    /// 根不存在返回空结果而不是错误；树内读不到的目录计入
    /// [`WalkSummary::unreadable_dirs`]，同样不算错误。
    fn walk(&self, root: &Path, opts: &WalkOptions) -> Result<WalkSummary, WalkError>;

    /// 返回实现种类，写进统计。
    fn kind(&self) -> WalkerKind;
}
