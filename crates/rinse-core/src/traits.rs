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
    pub path: PathBuf,
    pub files: u64,
    pub bytes: u64,
    pub oldest_unix: Option<u64>,
    pub newest_unix: Option<u64>,
}

/// 一次遍历的结果。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct WalkSummary {
    pub root: PathBuf,
    pub files: u64,
    pub dirs: u64,
    pub bytes: u64,
    pub oldest_unix: Option<u64>,
    pub newest_unix: Option<u64>,
    pub children: Vec<ChildSummary>,
    pub unreadable_dirs: u64,
    pub warnings: Vec<String>,
    pub elapsed_ms: u64,
    pub walker: WalkerKind,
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
    pub id: TargetId,
    pub display_zh: String,
    pub kind: EntryKind,
    pub risk: Risk,
    pub path: PathBuf,
    /// 空表示该目标不参与任何面板（例如 M1 的废纸篓）。
    pub panels: Vec<Panel>,
    pub note: String,
}

impl TargetSpec {
    #[must_use]
    pub fn new(
        id: impl Into<TargetId>,
        display_zh: impl Into<String>,
        kind: EntryKind,
        risk: Risk,
        path: PathBuf,
        panels: Vec<Panel>,
        note: impl Into<String>,
    ) -> Self {
        Self {
            id: id.into(),
            display_zh: display_zh.into(),
            kind,
            risk,
            path,
            panels,
            note: note.into(),
        }
    }

    /// 该目标是否参与指定面板。
    #[must_use]
    pub fn participates(&self, panel: Panel) -> bool {
        self.panels.contains(&panel)
    }
}

/// 遍历失败。
#[derive(Debug, thiserror::Error)]
pub enum WalkError {
    #[error("无法访问 {path}: {source}")]
    Io {
        path: PathBuf,
        #[source]
        source: std::io::Error,
    },
    #[error("{0}")]
    Other(String),
}

/// 遍历器：把一棵目录树汇总成 [`WalkSummary`]。
///
/// 实现必须遵守：不跟随符号链接、硬链接只计一次、跨设备停止、只读。
pub trait Walker {
    fn walk(&self, root: &Path, opts: &WalkOptions) -> Result<WalkSummary, WalkError>;

    /// 返回实现种类，写进统计。
    fn kind(&self) -> WalkerKind;
}
