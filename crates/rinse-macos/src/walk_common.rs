//! 两个 walker（`fast_walk` / `portable_walk`）共用的部分：根路径判定、子树累计、
//! 告警上限与收尾。
//!
//! 放在独立模块里，保证快慢实现共用同一套计数与时间口径，不会各自漂移。

use std::fs;
use std::io;
use std::path::{Path, PathBuf};
use std::time::Instant;

use rinse_core::{ChildSummary, WalkError, WalkSummary, WalkerKind};

/// 逐条记录不可读目录的条数上限；超出后只计数，避免 JSON 被几百条警告撑爆。
pub(crate) const MAX_WARNINGS: usize = 20;

/// 遍历开始前对根路径的判定。
pub(crate) enum WalkRoot {
    /// 根是目录，需要遍历；附带元数据（用来取根所在设备号）。
    Directory(fs::Metadata),
    /// 根不存在或是单个文件：结果已经确定，不需要遍历。
    Settled(WalkSummary),
}

/// 判定根路径属于哪种情形。
///
/// 用的是 `fs::metadata`，所以**根路径自身**如果是符号链接会被跟随；
/// 遍历过程中遇到的符号链接则一律不跟随。
pub(crate) fn classify_root(
    root: &Path,
    walker: WalkerKind,
    start: Instant,
) -> Result<WalkRoot, WalkError> {
    let meta = match fs::metadata(root) {
        Ok(meta) => meta,
        // 目标路径不存在是正常情况：返回空结果，不当作错误。
        Err(err) if err.kind() == io::ErrorKind::NotFound => {
            return Ok(WalkRoot::Settled(WalkSummary::empty(root, walker)));
        }
        Err(source) => return Err(io_error(root, source)),
    };
    if meta.is_dir() {
        return Ok(WalkRoot::Directory(meta));
    }

    let modified = modified_unix(&meta);
    let mut summary = WalkSummary::empty(root, walker);
    summary.files = 1;
    summary.bytes = meta.len();
    summary.oldest_unix = modified;
    summary.newest_unix = modified;
    summary.elapsed_ms = elapsed_ms(start);
    Ok(WalkRoot::Settled(summary))
}

/// 根路径本身访问失败时的错误。
pub(crate) fn io_error(root: &Path, source: io::Error) -> WalkError {
    WalkError::Io {
        path: root.to_path_buf(),
        source,
    }
}

/// 一棵子树的累计量。
#[derive(Debug, Default)]
pub(crate) struct SubtreeTotals {
    pub(crate) files: u64,
    pub(crate) dirs: u64,
    pub(crate) bytes: u64,
    pub(crate) oldest_unix: Option<u64>,
    pub(crate) newest_unix: Option<u64>,
    /// 只有根目录层需要：一级子项的汇总，供 UI 展示「哪几块最占地方」。
    pub(crate) children: Vec<ChildSummary>,
}

/// 遍历结束时，累计量之外的收尾信息。
pub(crate) struct WalkEnd<'a> {
    pub(crate) root: &'a Path,
    pub(crate) walker: WalkerKind,
    pub(crate) start: Instant,
    pub(crate) unreadable_dirs: u64,
    /// 已逐条记录的不可读告警（不超过 [`MAX_WARNINGS`] 条）。
    pub(crate) warnings: Vec<String>,
    pub(crate) partial: bool,
}

impl SubtreeTotals {
    /// 把一棵子树并进来。
    pub(crate) fn merge(&mut self, other: Self) {
        self.files = self.files.saturating_add(other.files);
        self.dirs = self.dirs.saturating_add(other.dirs);
        self.bytes = self.bytes.saturating_add(other.bytes);
        self.oldest_unix = [self.oldest_unix, other.oldest_unix]
            .into_iter()
            .flatten()
            .min();
        self.newest_unix = [self.newest_unix, other.newest_unix]
            .into_iter()
            .flatten()
            .max();
        self.children.extend(other.children);
    }

    /// 计入一个普通文件：文件数、字节数与修改时间的最小/最大值。
    pub(crate) fn record_file(&mut self, bytes: u64, modified_unix: Option<u64>) {
        self.files = self.files.saturating_add(1);
        self.bytes = self.bytes.saturating_add(bytes);
        if let Some(seconds) = modified_unix {
            self.oldest_unix = Some(self.oldest_unix.map_or(seconds, |cur| cur.min(seconds)));
            self.newest_unix = Some(self.newest_unix.map_or(seconds, |cur| cur.max(seconds)));
        }
    }

    /// 把这棵子树折成根目录下的一条一级子项。
    pub(crate) fn child_summary(&self, path: PathBuf) -> ChildSummary {
        ChildSummary {
            path,
            files: self.files,
            bytes: self.bytes,
            oldest_unix: self.oldest_unix,
            newest_unix: self.newest_unix,
        }
    }

    /// 收尾成对外的 [`WalkSummary`]。
    ///
    /// `children` 在这里按路径排序：结果不能依赖遍历顺序，同样的输入必须产出同样的 JSON。
    pub(crate) fn into_summary(mut self, end: WalkEnd<'_>) -> WalkSummary {
        self.children
            .sort_by(|left, right| left.path.cmp(&right.path));
        WalkSummary {
            root: end.root.to_path_buf(),
            files: self.files,
            dirs: self.dirs,
            bytes: self.bytes,
            oldest_unix: self.oldest_unix,
            newest_unix: self.newest_unix,
            children: self.children,
            unreadable_dirs: end.unreadable_dirs,
            warnings: with_overflow_line(end.unreadable_dirs, end.warnings),
            elapsed_ms: elapsed_ms(end.start),
            walker: end.walker,
            partial: end.partial,
        }
    }
}

/// 根目录下一个被计入统计的普通文件。
pub(crate) fn counted_file(path: PathBuf, bytes: u64, modified_unix: Option<u64>) -> ChildSummary {
    ChildSummary {
        path,
        files: 1,
        bytes,
        oldest_unix: modified_unix,
        newest_unix: modified_unix,
    }
}

/// 根目录下一个**不重复计入**的文件：它是硬链接，同一份数据已经在别处计过。
///
/// 仍然产出一条子项，保证 `children` 的路径集合完整；数值全部为 0。
pub(crate) fn already_counted_file(path: PathBuf) -> ChildSummary {
    ChildSummary {
        path,
        files: 0,
        bytes: 0,
        oldest_unix: None,
        newest_unix: None,
    }
}

/// 文件系统的修改时间 → Unix 秒；取不到或早于 epoch 时返回 `None`。
pub(crate) fn modified_unix(meta: &fs::Metadata) -> Option<u64> {
    meta.modified()
        .ok()?
        .duration_since(std::time::UNIX_EPOCH)
        .ok()
        .map(|duration| duration.as_secs())
}

/// 记一条不可读告警（超出上限后静默丢弃，计数仍由调用方维护）。
pub(crate) fn push_warning(warnings: &mut Vec<String>, path: &Path, detail: &str) {
    if warnings.len() < MAX_WARNINGS {
        warnings.push(format!("无法读取 {}：{detail}", path.display()));
    }
}

/// 不可读目录多于已逐条记录的告警时，补一行「另有 N 个」的汇总。
fn with_overflow_line(unreadable_dirs: u64, mut warnings: Vec<String>) -> Vec<String> {
    let listed = u64::try_from(warnings.len()).unwrap_or(u64::MAX);
    if unreadable_dirs > listed {
        warnings.push(format!(
            "另有 {} 个目录不可读，未逐条列出",
            unreadable_dirs - listed
        ));
    }
    warnings
}

/// 从 `start` 到现在的毫秒数，溢出时饱和。
fn elapsed_ms(start: Instant) -> u64 {
    u64::try_from(start.elapsed().as_millis()).unwrap_or(u64::MAX)
}
