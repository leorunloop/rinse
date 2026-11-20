//! 便携遍历：`walkdir` 实现的参考版本（oracle），也是 `--walker portable` 的运行期实现。
//!
//! 语义与 [`crate::FastWalker`] 完全一致：不跟随符号链接、`nlink > 1` 的文件按
//! `(devid, fileid)` 去重、跨设备停止下降、`max_seconds` 到点置 `partial`、不可读目录
//! 只记 warning。它慢在「每个条目一次 `lstat`」，因此只用于对照与兼容，不是默认路径。
//!
//! 与快实现一样，`children` 排序后返回；进度上报只由 `FastWalker` 提供（本实现作为
//! oracle 保持简单，`WalkOptions::progress` 在这里被忽略）。

use std::collections::HashSet;
use std::fs;
use std::io;
use std::os::unix::fs::MetadataExt;
use std::path::Path;
use std::time::{Duration, Instant};

use rinse_core::{ChildSummary, WalkError, WalkOptions, WalkSummary, Walker, WalkerKind};
use walkdir::WalkDir;

use crate::walk_common::{Agg, finish_warnings, finished_elapsed_ms, modified_unix, push_warning};

/// `walkdir` 参考实现。
#[derive(Debug, Default, Clone, Copy)]
pub struct PortableWalker;

impl Walker for PortableWalker {
    fn walk(&self, root: &Path, opts: &WalkOptions) -> Result<WalkSummary, WalkError> {
        let start = Instant::now();

        let root_meta = match fs::metadata(root) {
            Ok(meta) => meta,
            Err(err) if err.kind() == io::ErrorKind::NotFound => {
                return Ok(WalkSummary::empty(root, WalkerKind::Portable));
            }
            Err(source) => {
                return Err(WalkError::Io {
                    path: root.to_path_buf(),
                    source,
                });
            }
        };

        if !root_meta.is_dir() {
            return Ok(single_file_summary(root, &root_meta, start));
        }

        let mut state = State::new(root_meta.dev(), opts, start);
        let mut agg = Agg::default();

        // 根目录只枚举一层：children 需要一级子项汇总，与 FastWalker 的输出口径一致。
        if state.should_enumerate(0) {
            let entries = match fs::read_dir(root) {
                Ok(entries) => entries,
                Err(source) => {
                    return Err(WalkError::Io {
                        path: root.to_path_buf(),
                        source,
                    });
                }
            };
            for entry in entries {
                if state.expired() {
                    break;
                }
                match entry {
                    Ok(entry) => state.handle_root_entry(&entry, &mut agg),
                    Err(err) => state.note_unreadable(root, &err.to_string()),
                }
            }
        }

        let unreadable_dirs = state.unreadable;
        let mut children = std::mem::take(&mut agg.children);
        children.sort_by(|left, right| left.path.cmp(&right.path));

        Ok(WalkSummary {
            root: root.to_path_buf(),
            files: agg.files,
            dirs: agg.dirs,
            bytes: agg.bytes,
            oldest_unix: agg.oldest_unix,
            newest_unix: agg.newest_unix,
            children,
            unreadable_dirs,
            warnings: finish_warnings(unreadable_dirs, state.warnings),
            elapsed_ms: finished_elapsed_ms(start),
            walker: WalkerKind::Portable,
            partial: state.partial,
        })
    }

    fn kind(&self) -> WalkerKind {
        WalkerKind::Portable
    }
}

/// 根路径是普通文件时的汇总。
fn single_file_summary(root: &Path, meta: &fs::Metadata, start: Instant) -> WalkSummary {
    let modified = modified_unix(meta);
    WalkSummary {
        root: root.to_path_buf(),
        files: 1,
        dirs: 0,
        bytes: meta.len(),
        oldest_unix: modified,
        newest_unix: modified,
        children: Vec::new(),
        unreadable_dirs: 0,
        warnings: Vec::new(),
        elapsed_ms: finished_elapsed_ms(start),
        walker: WalkerKind::Portable,
        partial: false,
    }
}

/// 一次遍历的可变状态（单线程，无需原子量）。
struct State {
    root_dev: u64,
    max_depth: Option<usize>,
    deadline: Option<Instant>,
    partial: bool,
    unreadable: u64,
    warnings: Vec<String>,
    hardlinks: HashSet<(u64, u64)>,
}

impl State {
    fn new(root_dev: u64, opts: &WalkOptions, start: Instant) -> Self {
        Self {
            root_dev,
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

    fn expired(&mut self) -> bool {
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

    /// 计入一个普通文件；硬链接（`nlink > 1`）按 `(dev, inode)` 只计第一次。
    fn count_file(&mut self, meta: &fs::Metadata) -> Option<u64> {
        if meta.nlink() > 1 && !self.hardlinks.insert((meta.dev(), meta.ino())) {
            return None;
        }
        Some(meta.size())
    }

    /// 处理根目录的一级子项，产出 `ChildSummary` 与总量。
    fn handle_root_entry(&mut self, entry: &fs::DirEntry, agg: &mut Agg) {
        let path = entry.path();
        let file_type = match entry.file_type() {
            Ok(file_type) => file_type,
            Err(err) => {
                self.note_unreadable(&path, &err.to_string());
                return;
            }
        };
        if file_type.is_symlink() {
            return;
        }
        if file_type.is_dir() {
            agg.dirs = agg.dirs.saturating_add(1);
            let meta = match entry.metadata() {
                Ok(meta) => meta,
                Err(err) => {
                    self.note_unreadable(&path, &err.to_string());
                    return;
                }
            };
            // 跨设备：计数但不下降。
            if meta.dev() != self.root_dev {
                return;
            }
            // 深度边界：子目录不会被枚举时，快实现也不会产出 child 条目。
            if !self.should_enumerate(1) {
                return;
            }
            let mut child = Agg::default();
            let subtree_depth = self.max_depth.map(|max| max.saturating_sub(1));
            self.walk_subtree(&path, subtree_depth, &mut child);
            agg.children.push(child.child_summary(path));
            agg.merge(child);
        } else if file_type.is_file() {
            let meta = match entry.metadata() {
                Ok(meta) => meta,
                Err(err) => {
                    self.note_unreadable(&path, &err.to_string());
                    return;
                }
            };
            let Some(bytes) = self.count_file(&meta) else {
                agg.children.push(ChildSummary {
                    path,
                    files: 0,
                    bytes: 0,
                    oldest_unix: None,
                    newest_unix: None,
                });
                return;
            };
            let modified = modified_unix(&meta);
            agg.files = agg.files.saturating_add(1);
            agg.bytes = agg.bytes.saturating_add(bytes);
            agg.note_time(modified);
            agg.children.push(ChildSummary {
                path,
                files: 1,
                bytes,
                oldest_unix: modified,
                newest_unix: modified,
            });
        }
    }

    /// 遍历一个子目录（`dir` 自身已由上层计入 `dirs`）。
    fn walk_subtree(&mut self, dir: &Path, max_depth: Option<usize>, agg: &mut Agg) {
        let mut builder = WalkDir::new(dir).follow_links(false);
        if let Some(depth) = max_depth {
            builder = builder.max_depth(depth);
        }
        let mut iter = builder.into_iter();
        while let Some(result) = iter.next() {
            if self.expired() {
                break;
            }
            let entry = match result {
                Ok(entry) => entry,
                Err(err) => {
                    let path = err
                        .path()
                        .map_or_else(|| dir.to_path_buf(), Path::to_path_buf);
                    self.note_unreadable(path.as_path(), &err.to_string());
                    continue;
                }
            };
            // 子树根（深度 0）已由上层计入，跳过。
            if entry.depth() == 0 {
                continue;
            }
            let file_type = entry.file_type();
            if file_type.is_symlink() {
                continue;
            }
            if file_type.is_dir() {
                agg.dirs = agg.dirs.saturating_add(1);
                match entry.metadata() {
                    Ok(meta) if meta.dev() != self.root_dev => iter.skip_current_dir(),
                    Ok(_) => {}
                    Err(err) => self.note_unreadable(entry.path(), &err.to_string()),
                }
            } else if file_type.is_file() {
                match entry.metadata() {
                    Ok(meta) => {
                        if let Some(bytes) = self.count_file(&meta) {
                            agg.files = agg.files.saturating_add(1);
                            agg.bytes = agg.bytes.saturating_add(bytes);
                            agg.note_time(modified_unix(&meta));
                        }
                    }
                    Err(err) => self.note_unreadable(entry.path(), &err.to_string()),
                }
            }
        }
    }
}
