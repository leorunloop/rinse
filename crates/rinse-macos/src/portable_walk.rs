//! 便携遍历：`walkdir` 实现的参考版本（oracle），也是 `--walker portable` 的运行期实现。
//!
//! 语义与 [`crate::FastWalker`] 完全一致：不跟随符号链接、`nlink > 1` 的文件按
//! `(设备号, 文件号)` 去重、跨设备停止下降、`max_seconds` 到点置 `partial`、不可读目录
//! 只记 warning。它慢在「每个条目一次 `lstat`」，因此只用于对照与兼容，不是默认路径。
//!
//! 进度输出只由 `FastWalker` 提供：本实现作为 oracle 保持简单，
//! `WalkOptions::progress` 在这里被忽略。

use std::collections::HashSet;
use std::fs;
use std::os::unix::fs::MetadataExt;
use std::path::{Path, PathBuf};
use std::time::{Duration, Instant};

use rinse_core::{WalkError, WalkOptions, WalkSummary, Walker, WalkerKind};
use walkdir::WalkDir;

use crate::walk_common::{
    SubtreeTotals, WalkEnd, WalkRoot, already_counted_file, classify_root, counted_file, io_error,
    modified_unix, push_warning,
};

/// `walkdir` 参考实现。
#[derive(Debug, Default, Clone, Copy)]
pub struct PortableWalker;

impl Walker for PortableWalker {
    fn walk(&self, root: &Path, opts: &WalkOptions) -> Result<WalkSummary, WalkError> {
        let start = Instant::now();
        let root_meta = match classify_root(root, WalkerKind::Portable, start)? {
            WalkRoot::Directory(meta) => meta,
            WalkRoot::Settled(summary) => return Ok(summary),
        };

        let mut state = WalkState::new(root_meta.dev(), opts, start);
        let mut totals = SubtreeTotals::default();

        // 根目录只枚举一层：children 需要一级子项汇总，与 FastWalker 的输出口径一致。
        if state.should_enumerate(0) {
            let entries = fs::read_dir(root).map_err(|source| io_error(root, source))?;
            for entry in entries {
                if state.is_expired() {
                    break;
                }
                match entry {
                    Ok(entry) => state.handle_root_entry(&entry, &mut totals),
                    Err(err) => state.note_unreadable(root, &err.to_string()),
                }
            }
        }

        Ok(totals.into_summary(WalkEnd {
            root,
            walker: WalkerKind::Portable,
            start,
            unreadable_dirs: state.unreadable,
            warnings: state.warnings,
            partial: state.partial,
        }))
    }

    fn kind(&self) -> WalkerKind {
        WalkerKind::Portable
    }
}

/// 一次遍历的可变状态（单线程，无需原子量）。
struct WalkState {
    root_device: u64,
    max_depth: Option<usize>,
    deadline: Option<Instant>,
    partial: bool,
    unreadable: u64,
    warnings: Vec<String>,
    /// 已经计过数的硬链接 `(设备号, 文件号)`。
    hardlinks: HashSet<(u64, u64)>,
}

impl WalkState {
    fn new(root_device: u64, opts: &WalkOptions, start: Instant) -> Self {
        Self {
            root_device,
            max_depth: opts.max_depth,
            deadline: opts
                .max_seconds
                .map(|seconds| start + Duration::from_secs(seconds)),
            partial: false,
            unreadable: 0,
            warnings: Vec::new(),
            hardlinks: HashSet::new(),
        }
    }

    fn should_enumerate(&self, depth: usize) -> bool {
        self.max_depth.is_none_or(|max| depth < max)
    }

    /// 时间预算是否已到。到点后置 `partial`，后续只做收尾。
    fn is_expired(&mut self) -> bool {
        if self.partial {
            return true;
        }
        let Some(deadline) = self.deadline else {
            return false;
        };
        if Instant::now() >= deadline {
            self.partial = true;
            return true;
        }
        false
    }

    fn note_unreadable(&mut self, path: &Path, detail: &str) {
        self.unreadable = self.unreadable.saturating_add(1);
        push_warning(&mut self.warnings, path, detail);
    }

    /// 取元数据；失败时记一次不可读并返回 `None`。
    fn metadata_or_note<E: std::fmt::Display>(
        &mut self,
        path: &Path,
        metadata: Result<fs::Metadata, E>,
    ) -> Option<fs::Metadata> {
        match metadata {
            Ok(meta) => Some(meta),
            Err(err) => {
                self.note_unreadable(path, &err.to_string());
                None
            }
        }
    }

    /// 这个文件该计入多少字节；硬链接（`nlink > 1`）按 `(设备号, 文件号)` 只计第一次，
    /// 之后再遇到返回 `None`。
    fn countable_bytes(&mut self, meta: &fs::Metadata) -> Option<u64> {
        if meta.nlink() > 1 && !self.hardlinks.insert((meta.dev(), meta.ino())) {
            return None;
        }
        Some(meta.size())
    }

    /// 处理根目录的一级子项，产出 `ChildSummary` 与总量。
    fn handle_root_entry(&mut self, entry: &fs::DirEntry, totals: &mut SubtreeTotals) {
        let path = entry.path();
        let Some(file_type) = self.file_type_or_note(&path, entry) else {
            return;
        };
        if file_type.is_dir() {
            self.handle_root_dir(path, entry, totals);
        } else if file_type.is_file() {
            self.handle_root_file(path, entry, totals);
        }
        // 符号链接不跟随；socket / fifo / 设备文件不参与空间统计。
    }

    fn file_type_or_note(&mut self, path: &Path, entry: &fs::DirEntry) -> Option<fs::FileType> {
        match entry.file_type() {
            Ok(file_type) => Some(file_type),
            Err(err) => {
                self.note_unreadable(path, &err.to_string());
                None
            }
        }
    }

    fn handle_root_dir(&mut self, path: PathBuf, entry: &fs::DirEntry, totals: &mut SubtreeTotals) {
        totals.dirs = totals.dirs.saturating_add(1);
        let Some(meta) = self.metadata_or_note(&path, entry.metadata()) else {
            return;
        };
        // 跨设备：计数但不下降。深度边界：子目录不会被枚举时，快实现也不会产出 child 条目。
        if meta.dev() != self.root_device || !self.should_enumerate(1) {
            return;
        }
        let mut subtree = SubtreeTotals::default();
        let subtree_depth = self.max_depth.map(|max| max.saturating_sub(1));
        self.walk_subtree(&path, subtree_depth, &mut subtree);
        totals.children.push(subtree.child_summary(path));
        totals.merge(subtree);
    }

    fn handle_root_file(
        &mut self,
        path: PathBuf,
        entry: &fs::DirEntry,
        totals: &mut SubtreeTotals,
    ) {
        let Some(meta) = self.metadata_or_note(&path, entry.metadata()) else {
            return;
        };
        let Some(bytes) = self.countable_bytes(&meta) else {
            totals.children.push(already_counted_file(path));
            return;
        };
        let modified = modified_unix(&meta);
        totals.record_file(bytes, modified);
        totals.children.push(counted_file(path, bytes, modified));
    }

    /// 遍历一个子目录（`dir` 自身已由上层计入 `dirs`）。
    fn walk_subtree(&mut self, dir: &Path, max_depth: Option<usize>, totals: &mut SubtreeTotals) {
        let mut builder = WalkDir::new(dir).follow_links(false);
        if let Some(depth) = max_depth {
            builder = builder.max_depth(depth);
        }
        let mut entries = builder.into_iter();
        while let Some(result) = entries.next() {
            if self.is_expired() {
                break;
            }
            let entry = match result {
                Ok(entry) => entry,
                Err(err) => {
                    let path = err.path().unwrap_or(dir).to_path_buf();
                    self.note_unreadable(&path, &err.to_string());
                    continue;
                }
            };
            // 子树根（深度 0）已由上层计入，跳过。
            if entry.depth() == 0 {
                continue;
            }
            let file_type = entry.file_type();
            if file_type.is_dir() {
                totals.dirs = totals.dirs.saturating_add(1);
                let is_other_device = self
                    .metadata_or_note(entry.path(), entry.metadata())
                    .is_some_and(|meta| meta.dev() != self.root_device);
                if is_other_device {
                    entries.skip_current_dir();
                }
            } else if file_type.is_file()
                && let Some(meta) = self.metadata_or_note(entry.path(), entry.metadata())
                && let Some(bytes) = self.countable_bytes(&meta)
            {
                totals.record_file(bytes, modified_unix(&meta));
            }
        }
    }
}
