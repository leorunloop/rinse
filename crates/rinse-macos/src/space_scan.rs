//! macOS 空间扫描驱动：只读遍历目录并填充紧凑 `SpaceTree`。
//!
//! 扫描只打开目录 fd，绝不打开文件内容；云端占位与 `.icloud` 占位直接记 0 B。
//! 跨卷、硬链接、Bundle 与权限失败都在这里收敛，调用方只看到一棵已聚合的树。

use std::collections::HashSet;
use std::ffi::OsStr;
use std::fs::File;
use std::io;
use std::os::fd::AsRawFd;
use std::os::unix::ffi::OsStrExt;
use std::os::unix::fs::MetadataExt;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::{Duration, Instant};

use rinse_core::space::{
    SpaceNodeKind, SpaceScanProgress, SpaceScanScope, SpaceTagFlags, SpaceTree, SpaceVolumeSummary,
    protect::{is_bundle_name, protected_match, semantic_tags},
};

use crate::PlatformError;
use crate::fast_walk::record::{self, EntryRecord, ObjectKind};

mod volume;

use self::volume::volume_summary;

/// 单次 `getattrlistbulk` 的缓冲区。
const ATTR_BUF_SIZE: usize = 64 * 1024;
/// 进度回报节流。
const PROGRESS_INTERVAL: Duration = Duration::from_millis(100);

/// 一次扫描的完整输出。
#[derive(Debug)]
pub struct SpaceScanOutput {
    /// 已聚合的树。
    pub tree: SpaceTree,
    /// 卷容量对账。
    pub volume: SpaceVolumeSummary,
    /// 是否被取消。
    pub cancelled: bool,
    /// 已扫目录数。
    pub dirs_scanned: u64,
    /// 已扫文件数。
    pub files_scanned: u64,
}

/// 扫描一个范围。根目录打不开时返回错误；子目录失败只累计受限目录数。
pub fn scan_space(
    scope: &SpaceScanScope,
    home: &Path,
    cancel: &AtomicBool,
    progress: &mut dyn FnMut(SpaceScanProgress),
) -> Result<SpaceScanOutput, PlatformError> {
    let root = resolve_root(scope, home)?;
    let metadata = std::fs::metadata(&root).map_err(|source| PlatformError::Io {
        path: root.clone(),
        source,
    })?;
    if !metadata.is_dir() {
        return Err(PlatformError::Io {
            path: root,
            source: io::Error::new(io::ErrorKind::NotADirectory, "空间扫描根必须是目录"),
        });
    }
    let mut scanner = Scanner::new(
        root.clone(),
        home.to_path_buf(),
        metadata.dev(),
        cancel,
        progress,
    );
    let root_result = scanner.walk_dir(&root, 0, true);
    if let Err(source) = root_result {
        return Err(PlatformError::Io { path: root, source });
    }
    scanner.tree.finalize_aggregates();
    let scanned_bytes = scanner.tree.node(0).map_or(0, |node| node.alloc_bytes);
    let volume = volume_summary(&scanner.root, scanned_bytes, scanner.inaccessible);
    let cancelled = cancel.load(Ordering::Relaxed);
    scanner.report(true);
    Ok(SpaceScanOutput {
        tree: scanner.tree,
        volume,
        cancelled,
        dirs_scanned: scanner.dirs,
        files_scanned: scanner.files,
    })
}

fn resolve_root(scope: &SpaceScanScope, home: &Path) -> Result<PathBuf, PlatformError> {
    let root = match scope {
        SpaceScanScope::Home => home.to_path_buf(),
        SpaceScanScope::FullDisk => {
            let data_root = PathBuf::from("/System/Volumes/Data");
            if data_root.is_dir() {
                data_root
            } else {
                PathBuf::from("/")
            }
        }
        SpaceScanScope::CustomPath { path } => path.clone(),
    };
    if !root.is_absolute() {
        return Err(PlatformError::Io {
            path: root,
            source: io::Error::new(io::ErrorKind::InvalidInput, "扫描根必须是绝对路径"),
        });
    }
    Ok(root)
}

struct Scanner<'a> {
    tree: SpaceTree,
    root: PathBuf,
    home: PathBuf,
    root_device: u64,
    cancel: &'a AtomicBool,
    progress: &'a mut dyn FnMut(SpaceScanProgress),
    start: Instant,
    last_progress: Instant,
    dirs: u64,
    files: u64,
    bytes: u64,
    inaccessible: u64,
    current_path: PathBuf,
    hardlinks: HashSet<(u64, u64)>,
    buffer: Vec<u8>,
}

/// 当前目录读完后待下钻的子目录；目录 fd 与缓冲区在入队前已经释放。
struct PendingDir {
    path: PathBuf,
    parent: u32,
    materialize: bool,
    bundle: bool,
    node_id: Option<u32>,
    modified_unix: u64,
}

impl<'a> Scanner<'a> {
    fn new(
        root: PathBuf,
        home: PathBuf,
        root_device: u64,
        cancel: &'a AtomicBool,
        progress: &'a mut dyn FnMut(SpaceScanProgress),
    ) -> Self {
        let tree = SpaceTree::new(root.clone(), home.clone());
        Self {
            tree,
            root,
            home,
            root_device,
            cancel,
            progress,
            start: Instant::now(),
            last_progress: Instant::now(),
            dirs: 0,
            files: 0,
            bytes: 0,
            inaccessible: 0,
            current_path: PathBuf::new(),
            hardlinks: HashSet::new(),
            buffer: vec![0; ATTR_BUF_SIZE],
        }
    }

    fn walk_dir(&mut self, path: &Path, parent: u32, materialize: bool) -> io::Result<DirTotals> {
        if self.cancel.load(Ordering::Relaxed) {
            return Ok(DirTotals::default());
        }
        self.dirs = self.dirs.saturating_add(1);
        self.current_path = path.to_path_buf();
        self.report(false);
        let dir = File::open(path)?;
        let mut attrs = record::requested_attributes();
        let mut buffer = if self.buffer.is_empty() {
            vec![0; ATTR_BUF_SIZE]
        } else {
            std::mem::take(&mut self.buffer)
        };
        let mut totals = DirTotals::default();
        let mut pending = Vec::new();
        let read_result = self.read_entries(
            &dir,
            path,
            parent,
            materialize,
            &mut attrs,
            &mut buffer,
            &mut totals,
            &mut pending,
        );
        self.buffer = buffer;
        drop(dir);
        if let Err(err) = read_result {
            if parent == 0 && materialize {
                return Err(err);
            }
            if err.kind() == io::ErrorKind::PermissionDenied {
                self.inaccessible = self.inaccessible.saturating_add(1);
            }
        }
        // 当前目录 fd 与缓冲区已经归还，下面每个子目录都独立复用同一份资源。
        for pending in pending {
            if self.cancel.load(Ordering::Relaxed) {
                break;
            }
            let child_totals =
                match self.walk_dir(&pending.path, pending.parent, pending.materialize) {
                    Ok(totals) => totals,
                    Err(err) => {
                        if err.kind() == io::ErrorKind::PermissionDenied {
                            self.inaccessible = self.inaccessible.saturating_add(1);
                        }
                        DirTotals::default()
                    }
                };
            if pending.bundle {
                if let Some(id) = pending.node_id {
                    self.tree.set_aggregate(
                        id,
                        child_totals.alloc,
                        child_totals.logical,
                        child_totals.files,
                        child_totals.modified.max(pending.modified_unix),
                    );
                } else {
                    totals.add(
                        child_totals.alloc,
                        child_totals.logical,
                        child_totals.files,
                        child_totals.modified,
                    );
                }
            } else if !pending.materialize {
                totals.add(
                    child_totals.alloc,
                    child_totals.logical,
                    child_totals.files,
                    child_totals.modified,
                );
            }
        }
        Ok(totals)
    }

    #[expect(
        clippy::too_many_arguments,
        reason = "目录读取需要同时传递 fd、路径、父节点与可复用的记录缓冲区"
    )]
    fn read_entries(
        &mut self,
        dir: &File,
        path: &Path,
        parent: u32,
        materialize: bool,
        attrs: &mut libc::attrlist,
        buffer: &mut [u8],
        totals: &mut DirTotals,
        pending: &mut Vec<PendingDir>,
    ) -> io::Result<()> {
        loop {
            if self.cancel.load(Ordering::Relaxed) {
                return Ok(());
            }
            // SAFETY: `dir` 持有有效 fd，`attrs` 是完整初始化且不被内核修改的请求，
            // `buffer` 是可写连续内存，长度按字节传入；内核不会写出界。
            let count = unsafe {
                libc::getattrlistbulk(
                    dir.as_raw_fd(),
                    (attrs as *mut libc::attrlist).cast(),
                    buffer.as_mut_ptr().cast(),
                    buffer.len(),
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
                return Ok(());
            }
            let mut remaining: &[u8] = buffer;
            for _ in 0..count {
                let Some((entry, rest)) = record::split_first(remaining) else {
                    return Err(io::Error::new(
                        io::ErrorKind::InvalidData,
                        "getattrlistbulk 返回的记录布局不符合预期",
                    ));
                };
                remaining = rest;
                self.handle_entry(path, parent, materialize, &entry, totals, pending);
            }
            self.report(false);
        }
    }

    #[expect(
        clippy::too_many_arguments,
        reason = "条目处理需要路径、父节点、是否落树与累计器，拆结构会引入临时分配"
    )]
    fn handle_entry(
        &mut self,
        parent_path: &Path,
        parent: u32,
        materialize: bool,
        entry: &EntryRecord<'_>,
        totals: &mut DirTotals,
        pending: &mut Vec<PendingDir>,
    ) {
        let name = String::from_utf8_lossy(entry.name).into_owned();
        if name.is_empty() {
            return;
        }
        let child_path = parent_path.join(OsStr::from_bytes(entry.name));
        let dataless = entry.is_dataless || name.to_ascii_lowercase().ends_with(".icloud");
        let mut tags = semantic_tags(&name, kind_for(entry.kind));
        if entry.is_hidden {
            tags = tags.union(SpaceTagFlags::HIDDEN);
        }
        if dataless {
            tags = tags.union(SpaceTagFlags::DATALESS);
        }
        if protected_match(&child_path, &self.home).is_some() {
            tags = tags.union(SpaceTagFlags::PROTECTED);
        }
        match entry.kind {
            ObjectKind::Regular => {
                self.handle_file(parent, materialize, &name, entry, tags, dataless, totals)
            }
            ObjectKind::Directory => self.handle_directory(
                parent,
                materialize,
                &name,
                &child_path,
                entry,
                tags,
                dataless,
                pending,
            ),
            ObjectKind::Symlink => {
                if materialize {
                    let _ = self.tree.insert_child(
                        parent,
                        &name,
                        SpaceNodeKind::Symlink,
                        0,
                        0,
                        entry.modified_unix.unwrap_or(0),
                        tags,
                    );
                }
            }
            ObjectKind::Other => {}
        }
    }

    #[expect(
        clippy::too_many_arguments,
        reason = "文件条目字段与累计器一次性传入，避免为每个文件分配中间结构"
    )]
    fn handle_file(
        &mut self,
        parent: u32,
        materialize: bool,
        name: &str,
        entry: &EntryRecord<'_>,
        mut tags: SpaceTagFlags,
        dataless: bool,
        totals: &mut DirTotals,
    ) {
        let logical = u64::try_from(entry.total_size).unwrap_or(0);
        let mut alloc = if dataless {
            0
        } else {
            u64::try_from(entry.alloc_size).unwrap_or(0)
        };
        if entry.link_count > 1 && !dataless {
            let first = self.hardlinks.insert((entry.device, entry.file_id));
            if !first {
                alloc = 0;
                tags = tags.union(SpaceTagFlags::HARDLINK_DUP);
            }
        }
        self.files = self.files.saturating_add(1);
        self.bytes = self.bytes.saturating_add(alloc);
        totals.add(alloc, logical, 1, entry.modified_unix.unwrap_or(0));
        if materialize {
            let _ = self.tree.insert_child(
                parent,
                name,
                SpaceNodeKind::File,
                alloc,
                logical,
                entry.modified_unix.unwrap_or(0),
                tags,
            );
        }
    }

    #[allow(
        clippy::too_many_arguments,
        reason = "目录条目字段一次性传入，避免中间结构"
    )]
    fn handle_directory(
        &mut self,
        parent: u32,
        materialize: bool,
        name: &str,
        child_path: &Path,
        entry: &EntryRecord<'_>,
        tags: SpaceTagFlags,
        dataless: bool,
        pending: &mut Vec<PendingDir>,
    ) {
        let bundle = is_bundle_name(name);
        let kind = if bundle {
            SpaceNodeKind::Bundle
        } else {
            SpaceNodeKind::Dir
        };
        let node_id = if materialize {
            self.tree.insert_child(
                parent,
                name,
                kind,
                0,
                0,
                entry.modified_unix.unwrap_or(0),
                tags,
            )
        } else {
            None
        };
        let cross_device = entry.device != self.root_device;
        if dataless || cross_device {
            if let Some(id) = node_id {
                self.tree
                    .set_aggregate(id, 0, 0, 0, entry.modified_unix.unwrap_or(0));
            }
            return;
        }
        pending.push(PendingDir {
            path: child_path.to_path_buf(),
            parent: node_id.unwrap_or(parent),
            materialize: materialize && !bundle,
            bundle,
            node_id,
            modified_unix: entry.modified_unix.unwrap_or(0),
        });
    }

    fn report(&mut self, force: bool) {
        if !force && self.last_progress.elapsed() < PROGRESS_INTERVAL {
            return;
        }
        self.last_progress = Instant::now();
        let elapsed_ms = u64::try_from(self.start.elapsed().as_millis()).unwrap_or(u64::MAX);
        (self.progress)(SpaceScanProgress {
            dirs_scanned: self.dirs,
            files_scanned: self.files,
            bytes_scanned: self.bytes,
            current_path: self.current_path.to_string_lossy().into_owned(),
            elapsed_ms,
            inaccessible_dir_count: self.inaccessible,
        });
    }
}

#[derive(Debug, Default, Clone, Copy)]
struct DirTotals {
    alloc: u64,
    logical: u64,
    files: u32,
    modified: u64,
}

impl DirTotals {
    fn add(&mut self, alloc: u64, logical: u64, files: u32, modified: u64) {
        self.alloc = self.alloc.saturating_add(alloc);
        self.logical = self.logical.saturating_add(logical);
        self.files = self.files.saturating_add(files);
        self.modified = self.modified.max(modified);
    }
}

fn kind_for(kind: ObjectKind) -> SpaceNodeKind {
    match kind {
        ObjectKind::Directory => SpaceNodeKind::Dir,
        ObjectKind::Regular => SpaceNodeKind::File,
        ObjectKind::Symlink | ObjectKind::Other => SpaceNodeKind::Symlink,
    }
}
