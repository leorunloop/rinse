//! 读一个目录：`getattrlistbulk` 批量取条目，子目录交给 rayon 并行下探。

use std::cell::RefCell;
use std::ffi::OsStr;
use std::fs::File;
use std::io;
use std::os::fd::AsRawFd;
use std::os::unix::ffi::OsStrExt;
use std::path::{Path, PathBuf};

use rayon::prelude::*;
use rinse_core::ChildSummary;

use super::context::WalkContext;
use super::record::{self, EntryRecord, ObjectKind};
use crate::walk_common::{SubtreeTotals, already_counted_file, counted_file};

/// `getattrlistbulk` 单次调用的缓冲区大小。
///
/// 单条记录上限约 1 KiB（`NAME_MAX` = 255，UTF-8 最多 3 字节/字符），64 KiB 足够容纳
/// 几十条到上千条记录，既摊薄系统调用又不会浪费缓存。
const ATTR_BUF_SIZE: usize = 64 * 1024;

thread_local! {
    /// 每个 rayon 工作线程复用一块缓冲区，避免每读一个目录都分配一次。
    static ATTR_BUF: RefCell<Vec<u8>> = RefCell::new(vec![0_u8; ATTR_BUF_SIZE]);
}

/// 扫描一棵子树。返回 `Err` 只表示**该目录打不开**（由上层决定记 warning 还是上抛）。
///
/// `collect_children` 只在根目录层为真：只有根的一级子项需要单独汇总。
pub(super) fn scan_dir(
    ctx: &WalkContext,
    path: &Path,
    depth: usize,
    collect_children: bool,
) -> io::Result<SubtreeTotals> {
    if !ctx.should_enumerate(depth) {
        return Ok(SubtreeTotals::default());
    }

    // 只读打开目录本身；fd 由 `File` 持有，任何退出路径都会关闭。
    let dir = File::open(path)?;
    let mut listing = DirListing::new(ctx, path, depth, collect_children);
    if let Err(err) = listing.read_all(&dir) {
        // 目录能打开但读不完（例如中途被删除或权限变化）：记一次不可读，保留已读部分。
        ctx.note_unreadable(path, &err.to_string());
    }
    // 递归前释放 fd：深度 × 并行度会同时占用不少描述符。
    drop(dir);

    let DirListing {
        mut totals,
        subdirs,
        file_children,
        ..
    } = listing;

    if !subdirs.is_empty() && !ctx.is_expired() {
        let subtrees: Vec<SubtreeTotals> = subdirs
            .par_iter()
            .map(|subdir| {
                scan_dir(ctx, subdir, depth + 1, false).unwrap_or_else(|err| {
                    ctx.note_unreadable(subdir, &err.to_string());
                    SubtreeTotals::default()
                })
            })
            .collect();

        for (subdir, subtree) in subdirs.into_iter().zip(subtrees) {
            if collect_children {
                totals.children.push(subtree.child_summary(subdir));
            }
            totals.merge(subtree);
        }
    }

    totals.children.extend(file_children);
    Ok(totals)
}

/// 单个目录的读取状态。
struct DirListing<'a> {
    ctx: &'a WalkContext,
    path: &'a Path,
    depth: usize,
    collect_children: bool,
    /// 本目录直接包含的文件与子目录的累计（不含子目录里面的内容）。
    totals: SubtreeTotals,
    /// 需要继续下探的子目录。
    subdirs: Vec<PathBuf>,
    /// `collect_children` 为真时，本目录下每个普通文件各一条。
    file_children: Vec<ChildSummary>,
}

impl<'a> DirListing<'a> {
    fn new(ctx: &'a WalkContext, path: &'a Path, depth: usize, collect_children: bool) -> Self {
        Self {
            ctx,
            path,
            depth,
            collect_children,
            totals: SubtreeTotals::default(),
            subdirs: Vec::new(),
            file_children: Vec::new(),
        }
    }

    /// 把目录读到底，或读到时间预算用尽为止。
    fn read_all(&mut self, dir: &File) -> io::Result<()> {
        let mut attrs = record::requested_attributes();
        ATTR_BUF.with_borrow_mut(|buf| {
            while !self.ctx.is_expired() {
                // SAFETY: `dir` 持有一个仍然有效的 fd；`attrs` 是完整初始化的 attrlist；
                // `buf` 是可写的连续内存，长度按字节传入，内核不会写出界。
                let count = unsafe {
                    libc::getattrlistbulk(
                        dir.as_raw_fd(),
                        (&raw mut attrs).cast(),
                        buf.as_mut_ptr().cast(),
                        buf.len(),
                        u64::from(libc::FSOPT_NOFOLLOW),
                    )
                };
                if count < 0 {
                    let err = io::Error::last_os_error();
                    if err.raw_os_error() == Some(libc::EINTR) {
                        continue;
                    }
                    return Err(err);
                }
                if count == 0 {
                    break;
                }

                let mut remaining = buf.as_slice();
                for _ in 0..count {
                    let (entry, rest) =
                        record::split_first(remaining).ok_or_else(malformed_record)?;
                    remaining = rest;
                    self.handle_entry(&entry);
                }
                self.ctx.maybe_report_progress();
            }
            Ok(())
        })
    }

    fn handle_entry(&mut self, entry: &EntryRecord<'_>) {
        match entry.kind {
            ObjectKind::Regular => self.handle_file(entry),
            ObjectKind::Directory => self.handle_subdir(entry),
            // 符号链接不跟随；socket / fifo / 设备文件不参与空间统计。
            ObjectKind::Symlink | ObjectKind::Other => {}
        }
    }

    fn handle_file(&mut self, entry: &EntryRecord<'_>) {
        // 硬链接（nlink > 1）指向的数据只在第一次遇到时计入。
        let is_counted =
            entry.link_count <= 1 || self.ctx.is_first_hardlink(entry.device, entry.file_id);
        let bytes = u64::try_from(entry.total_size).unwrap_or(0);
        if is_counted {
            self.totals.record_file(bytes, entry.modified_unix);
            self.ctx.note_file_progress(bytes);
        }
        if self.collect_children {
            let path = self.child_path(entry);
            self.file_children.push(if is_counted {
                counted_file(path, bytes, entry.modified_unix)
            } else {
                already_counted_file(path)
            });
        }
    }

    fn handle_subdir(&mut self, entry: &EntryRecord<'_>) {
        self.totals.dirs = self.totals.dirs.saturating_add(1);
        self.ctx.note_dir_progress();
        // 跨设备（外接盘、网络卷、磁盘镜像）与深度上限：计数但不再下降。
        if self.ctx.is_root_device(entry.device) && self.ctx.should_enumerate(self.depth + 1) {
            self.subdirs.push(self.child_path(entry));
        }
    }

    fn child_path(&self, entry: &EntryRecord<'_>) -> PathBuf {
        self.path.join(OsStr::from_bytes(entry.name))
    }
}

fn malformed_record() -> io::Error {
    io::Error::new(
        io::ErrorKind::InvalidData,
        "getattrlistbulk 返回的记录布局不符合预期",
    )
}
