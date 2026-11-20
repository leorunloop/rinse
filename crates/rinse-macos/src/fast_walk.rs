//! 快遍历：`open(O_RDONLY|O_DIRECTORY|O_CLOEXEC)` + `getattrlistbulk(2)` + rayon。
//!
//! 相比 `readdir` + 逐条 `lstat`（`du` / `find` / `walkdir` 的做法），这里一次系统调用
//! 就能拿到一批条目连同名字、类型、大小、链接数与修改时间，系统调用次数从
//! 「每个条目一次 `lstat`」降到「每个目录 1 + ⌈条目数 / 每批条数⌉ 次 `getattrlistbulk`」。
//!
//! # 与 `PortableWalker` 的共同语义
//!
//! 1. 不跟随符号链接：`VLNK` 条目直接跳过，不计入 `files` / `bytes`；
//! 2. `nlink > 1` 的文件按 `(devid, fileid)` 去重，同一份数据只计一次；
//! 3. 子项 `devid` 与根不同即停止下降（跨设备边界，外接盘/网络卷不进统计）；
//! 4. 到达 `max_seconds` 时停止提交新目录，已完成部分照常返回，`partial = true`；
//! 5. 不可读目录记入 `unreadable_dirs` 与 `warnings`，不返回 `Err` 让整次扫描失败；
//! 6. `children` 排序后返回，保证同样的输入产出同样的 JSON。
//!
//! # 属性区布局（已在本机用 C 探针逐字节验证，2026-11-20）
//!
//! 每条记录以 `u32` 长度开头（长度包含自身），随后是 `attribute_set_t`（5 × `u32`）。
//! **`ATTR_CMN_RETURNED_ATTRS` 是 `getattrlistbulk` 的必需属性**（不请求它内核直接
//! 返回 `EINVAL`），且请求后内核总是把它放在第一个属性。
//!
//! 之后按属性位序排布：`ATTR_CMN_NAME`（`attrreference_t`，8 字节，数据偏移相对
//! **该 attrreference 自身**）→ `ATTR_CMN_DEVID`（`i32`，4）→ `ATTR_CMN_OBJTYPE`（`u32`，4）
//! → `ATTR_CMN_MODTIME`（`timespec`，16）→ `ATTR_CMN_FILEID`（`u64`，8）→
//! `ATTR_FILE_LINKCOUNT`（`u32`，4）→ `ATTR_FILE_TOTALSIZE`（`i64`，8）。
//! 所有属性一律 4 字节对齐（包括 64 位类型），因此这里不做任何填充计算。
//! 名称数据紧跟在属性区之后（记录尾部）。

use std::collections::HashSet;
use std::ffi::{CString, OsStr};
use std::io;
use std::os::unix::ffi::OsStrExt;
use std::os::unix::fs::MetadataExt;
use std::path::{Path, PathBuf};
use std::sync::Mutex;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::time::{Duration, Instant};

use rayon::prelude::*;
use rinse_core::{ChildSummary, WalkError, WalkOptions, WalkSummary, Walker, WalkerKind};

use crate::walk_common::{Agg, finish_warnings, finished_elapsed_ms, modified_unix, push_warning};

/// `getattrlistbulk` 单次调用的缓冲区大小。
///
/// 单条记录上限约 1 KiB（`NAME_MAX` = 255，UTF-8 最多 3 字节/字符），64 KiB 足够容纳
/// 几十条到上千条记录，既摊薄系统调用又不会浪费缓存。
const ATTR_BUF_SIZE: usize = 64 * 1024;

/// 进度上报间隔（毫秒）。
const PROGRESS_INTERVAL_MS: u64 = 200;

/// 目录项类型，取值来自 `sys/vnode.h` 的 `enum vtype`（libc 未导出这些常量）。
const VREG: u32 = 1;
const VDIR: u32 = 2;
const VLNK: u32 = 5;

/// macOS 快遍历实现。
#[derive(Debug, Clone, Copy)]
pub struct FastWalker {
    /// 是否默认向 stderr 打进度（与 [`WalkOptions::progress`] 取或）。
    progress: bool,
}

impl FastWalker {
    /// `progress = true` 时每 200 ms 向 stderr 输出一行进度。
    #[must_use]
    pub fn new(progress: bool) -> Self {
        Self { progress }
    }
}

impl Default for FastWalker {
    fn default() -> Self {
        Self::new(false)
    }
}

impl Walker for FastWalker {
    fn walk(&self, root: &Path, opts: &WalkOptions) -> Result<WalkSummary, WalkError> {
        let start = Instant::now();

        let meta = match std::fs::metadata(root) {
            Ok(meta) => meta,
            // 目标路径不存在是正常情况：返回空结果，不当作错误。
            Err(err) if err.kind() == io::ErrorKind::NotFound => {
                return Ok(WalkSummary::empty(root, WalkerKind::Fast));
            }
            Err(source) => {
                return Err(WalkError::Io {
                    path: root.to_path_buf(),
                    source,
                });
            }
        };

        if !meta.is_dir() {
            return Ok(single_file_summary(root, &meta, start));
        }

        let ctx = Context::new(meta.dev() as i32, opts, start, self.progress);
        let mut agg = match scan_dir(&ctx, root, 0, true) {
            Ok(agg) => agg,
            Err(err) if err.kind() == io::ErrorKind::NotFound => {
                return Ok(WalkSummary::empty(root, WalkerKind::Fast));
            }
            Err(source) => {
                return Err(WalkError::Io {
                    path: root.to_path_buf(),
                    source,
                });
            }
        };

        let unreadable_dirs = ctx.unreadable_dirs();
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
            warnings: finish_warnings(unreadable_dirs, ctx.take_warnings()),
            elapsed_ms: finished_elapsed_ms(start),
            walker: WalkerKind::Fast,
            partial: ctx.partial(),
        })
    }

    fn kind(&self) -> WalkerKind {
        WalkerKind::Fast
    }
}

/// 根路径是普通文件（而不是目录）时的汇总。
fn single_file_summary(root: &Path, meta: &std::fs::Metadata, start: Instant) -> WalkSummary {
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
        walker: WalkerKind::Fast,
        partial: false,
    }
}

/// 一次遍历的共享上下文：并行子任务只读它，计数器用原子变量。
struct Context {
    root_dev: i32,
    max_depth: Option<usize>,
    deadline: Option<Instant>,
    start: Instant,
    progress: bool,
    stop: AtomicBool,
    unreadable: AtomicU64,
    warnings: Mutex<Vec<String>>,
    hardlinks: Mutex<HashSet<(u32, u64)>>,
    files: AtomicU64,
    dirs: AtomicU64,
    bytes: AtomicU64,
    last_progress_ms: AtomicU64,
}

impl Context {
    fn new(root_dev: i32, opts: &WalkOptions, start: Instant, walker_progress: bool) -> Self {
        Self {
            root_dev,
            max_depth: opts.max_depth,
            deadline: opts
                .max_seconds
                .map(|seconds| start + Duration::from_secs(seconds)),
            start,
            progress: walker_progress || opts.progress,
            stop: AtomicBool::new(false),
            unreadable: AtomicU64::new(0),
            warnings: Mutex::new(Vec::new()),
            hardlinks: Mutex::new(HashSet::new()),
            files: AtomicU64::new(0),
            dirs: AtomicU64::new(0),
            bytes: AtomicU64::new(0),
            last_progress_ms: AtomicU64::new(0),
        }
    }

    /// 该深度上的目录是否需要枚举其条目。
    ///
    /// 与 `walkdir::WalkDir::max_depth` 对齐：根目录是深度 0，`max_depth = 0` 时只返回根。
    fn should_enumerate(&self, depth: usize) -> bool {
        self.max_depth.is_none_or(|max| depth < max)
    }

    /// 时间预算是否已到。到点后置 `stop`，后续只做收尾。
    fn expired(&self) -> bool {
        if self.stop.load(Ordering::Relaxed) {
            return true;
        }
        let Some(deadline) = self.deadline else {
            return false;
        };
        if Instant::now() >= deadline {
            self.stop.store(true, Ordering::Relaxed);
            return true;
        }
        false
    }

    fn partial(&self) -> bool {
        self.stop.load(Ordering::Relaxed)
    }

    fn unreadable_dirs(&self) -> u64 {
        self.unreadable.load(Ordering::Relaxed)
    }

    fn take_warnings(&self) -> Vec<String> {
        std::mem::take(&mut *self.lock_warnings())
    }

    fn lock_warnings(&self) -> std::sync::MutexGuard<'_, Vec<String>> {
        self.warnings
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner)
    }

    fn note_unreadable(&self, path: &Path, detail: &str) {
        self.unreadable.fetch_add(1, Ordering::Relaxed);
        push_warning(&mut self.lock_warnings(), path, detail);
    }

    /// 返回 `true` 表示这份硬链接数据第一次被看见（应当计入统计）。
    fn first_hardlink(&self, devid: i32, fileid: u64) -> bool {
        let mut seen = self
            .hardlinks
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        seen.insert((devid as u32, fileid))
    }

    /// 每 200 ms 最多打印一行进度；多线程用 CAS 保证同一时刻只有一个线程输出。
    fn maybe_report_progress(&self) {
        if !self.progress {
            return;
        }
        let now_ms = u64::try_from(self.start.elapsed().as_millis()).unwrap_or(u64::MAX);
        let last = self.last_progress_ms.load(Ordering::Relaxed);
        if now_ms.saturating_sub(last) < PROGRESS_INTERVAL_MS {
            return;
        }
        if self
            .last_progress_ms
            .compare_exchange(last, now_ms, Ordering::Relaxed, Ordering::Relaxed)
            .is_err()
        {
            return;
        }
        let files = self.files.load(Ordering::Relaxed);
        let dirs = self.dirs.load(Ordering::Relaxed);
        let bytes = self.bytes.load(Ordering::Relaxed);
        eprintln!("[rinse] 进度 files={files} dirs={dirs} bytes={bytes} elapsed={now_ms}ms");
    }
}

/// 扫描一棵子树。返回 `Err` 只表示**该目录打不开**（由上层决定记 warning 还是上抛）。
fn scan_dir(ctx: &Context, path: &Path, depth: usize, collect_children: bool) -> io::Result<Agg> {
    if !ctx.should_enumerate(depth) {
        return Ok(Agg::default());
    }

    let dir = DirHandle::open(path)?;
    let mut listing = Listing::new(ctx, path, depth, collect_children);
    if let Err(err) = listing.run(&dir) {
        // 目录能打开但读不完（例如中途被删除或权限变化）：记一次不可读，保留已读部分。
        ctx.note_unreadable(path, &err.to_string());
    }
    // 递归前释放 fd：深度 × 并行度会同时占用不少描述符。
    drop(dir);

    let Listing {
        mut agg,
        dir_paths,
        file_children,
        ..
    } = listing;

    if !dir_paths.is_empty() && !ctx.expired() {
        let child_aggs: Vec<Agg> = dir_paths
            .par_iter()
            .map(|child| match scan_dir(ctx, child, depth + 1, false) {
                Ok(child_agg) => child_agg,
                Err(err) => {
                    ctx.note_unreadable(child, &err.to_string());
                    Agg::default()
                }
            })
            .collect();

        for (child_path, child_agg) in dir_paths.iter().zip(child_aggs) {
            if collect_children {
                agg.children
                    .push(child_agg.child_summary(child_path.clone()));
            }
            agg.merge(child_agg);
        }
    }

    agg.children.extend(file_children);
    Ok(agg)
}

/// 单个目录的读取状态。
struct Listing<'a> {
    ctx: &'a Context,
    path: &'a Path,
    depth: usize,
    collect_children: bool,
    agg: Agg,
    dir_paths: Vec<PathBuf>,
    file_children: Vec<ChildSummary>,
    /// 当前批次里下一条记录在缓冲区中的偏移。
    record_offset: usize,
}

impl<'a> Listing<'a> {
    fn new(ctx: &'a Context, path: &'a Path, depth: usize, collect_children: bool) -> Self {
        Self {
            ctx,
            path,
            depth,
            collect_children,
            agg: Agg::default(),
            dir_paths: Vec::new(),
            file_children: Vec::new(),
            record_offset: 0,
        }
    }

    fn run(&mut self, dir: &DirHandle) -> io::Result<()> {
        let mut attrlist = build_attrlist();
        ATTR_BUF.with(|cell| {
            let mut buf = cell.borrow_mut();
            loop {
                if self.ctx.expired() {
                    break;
                }
                // SAFETY: `dir.raw()` 是 open 返回且仍有效的目录 fd；`attrlist` 是完整初始化的
                // 内核 ABI 结构体；`buf` 是可写、足够大的连续内存，长度按字节传入。
                let count = unsafe {
                    libc::getattrlistbulk(
                        dir.raw(),
                        (&raw mut attrlist).cast(),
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
                self.record_offset = 0;
                let records = buf.as_slice();
                for _ in 0..count {
                    self.handle_record(records)?;
                }
                self.ctx.maybe_report_progress();
            }
            Ok(())
        })
    }

    /// 解析缓冲区里的下一条记录并累计。
    fn handle_record(&mut self, buf: &[u8]) -> io::Result<()> {
        let offset = self.record_offset;
        let len = read_u32(buf, offset).ok_or_else(malformed_record)? as usize;
        let end = offset
            .checked_add(len)
            .filter(|end| *end <= buf.len())
            .ok_or_else(malformed_record)?;
        if len < 24 {
            return Err(malformed_record());
        }
        let parsed = {
            let record = &buf[offset..end];
            parse_record(record).ok_or_else(malformed_record)?
        };
        self.record_offset = end;
        self.handle_entry(&parsed);
        Ok(())
    }

    fn handle_entry(&mut self, parsed: &Parsed<'_>) {
        let ctx = self.ctx;
        match parsed.objtype {
            VREG => {
                let mut counted = true;
                if parsed.linkcount > 1 {
                    counted = ctx.first_hardlink(parsed.devid, parsed.fileid);
                }
                let bytes = u64::try_from(parsed.totalsize).unwrap_or(0);
                if counted {
                    self.agg.files = self.agg.files.saturating_add(1);
                    self.agg.bytes = self.agg.bytes.saturating_add(bytes);
                    self.agg.note_time(parsed.mtime);
                    if ctx.progress {
                        ctx.files.fetch_add(1, Ordering::Relaxed);
                        ctx.bytes.fetch_add(bytes, Ordering::Relaxed);
                    }
                }
                if self.collect_children {
                    let path = self.path.join(OsStr::from_bytes(parsed.name));
                    let (files, bytes, modified) = if counted {
                        (1, bytes, parsed.mtime)
                    } else {
                        (0, 0, None)
                    };
                    self.file_children.push(ChildSummary {
                        path,
                        files,
                        bytes,
                        oldest_unix: modified,
                        newest_unix: modified,
                    });
                }
            }
            VDIR => {
                self.agg.dirs = self.agg.dirs.saturating_add(1);
                if ctx.progress {
                    ctx.dirs.fetch_add(1, Ordering::Relaxed);
                }
                // 跨设备（外接盘、网络卷、磁盘镜像）与深度上限：计数但不再下降。
                if parsed.devid == ctx.root_dev && ctx.should_enumerate(self.depth + 1) {
                    self.dir_paths
                        .push(self.path.join(OsStr::from_bytes(parsed.name)));
                }
            }
            VLNK => {}
            // socket / fifo / 设备文件等不参与空间统计。
            _ => {}
        }
    }
}

/// `getattrlistbulk` 的返回属性规格。
///
/// 注意 `ATTR_CMN_RETURNED_ATTRS` 是 `getattrlistbulk` 的**必需**属性：不请求它内核返回 `EINVAL`。
fn build_attrlist() -> libc::attrlist {
    libc::attrlist {
        bitmapcount: libc::ATTR_BIT_MAP_COUNT,
        reserved: 0,
        commonattr: libc::ATTR_CMN_RETURNED_ATTRS
            | libc::ATTR_CMN_NAME
            | libc::ATTR_CMN_DEVID
            | libc::ATTR_CMN_OBJTYPE
            | libc::ATTR_CMN_MODTIME
            | libc::ATTR_CMN_FILEID,
        volattr: 0,
        dirattr: 0,
        fileattr: libc::ATTR_FILE_LINKCOUNT | libc::ATTR_FILE_TOTALSIZE,
        forkattr: 0,
    }
}

/// 一条解析后的目录项。
struct Parsed<'a> {
    name: &'a [u8],
    objtype: u32,
    devid: i32,
    fileid: u64,
    linkcount: u32,
    totalsize: i64,
    mtime: Option<u64>,
}

/// 解析一条记录。返回 `None` 表示缓冲区里的布局不符合预期（当作不可读处理）。
fn parse_record(record: &[u8]) -> Option<Parsed<'_>> {
    // 前 4 字节是记录长度，随后是 attribute_set_t：common / vol / dir / file / fork。
    let common = read_u32(record, 4)?;
    let fileattr = read_u32(record, 16)?;
    let mut offset = 24_usize;

    let mut name: Option<&[u8]> = None;
    if common & libc::ATTR_CMN_NAME != 0 {
        let ref_offset = offset;
        let data_offset = read_i32(record, offset)?;
        let length = read_u32(record, offset + 4)? as usize;
        offset += 8;
        if length == 0 {
            return None;
        }
        // attrreference 的 attr_dataoffset 相对「该 attrreference 自身」（已逐字节验证），
        // 不是相对记录起点；name 数据长度包含结尾的 NUL。
        let start = ref_offset.checked_add_signed(data_offset as isize)?;
        let bytes = record.get(start..start.checked_add(length)?)?;
        name = Some(bytes.strip_suffix(b"\0").unwrap_or(bytes));
    }

    let mut devid = 0_i32;
    if common & libc::ATTR_CMN_DEVID != 0 {
        devid = read_i32(record, offset)?;
        offset += 4;
    }

    let mut objtype = 0_u32;
    if common & libc::ATTR_CMN_OBJTYPE != 0 {
        objtype = read_u32(record, offset)?;
        offset += 4;
    }

    let mut mtime = None;
    if common & libc::ATTR_CMN_MODTIME != 0 {
        let seconds = read_i64(record, offset)?;
        if seconds > 0 {
            mtime = Some(u64::try_from(seconds).ok()?);
        }
        offset += 16;
    }

    let mut fileid = 0_u64;
    if common & libc::ATTR_CMN_FILEID != 0 {
        fileid = read_u64(record, offset)?;
        offset += 8;
    }

    // 文件属性按位序排列：ATTR_FILE_LINKCOUNT 在 ATTR_FILE_TOTALSIZE 之前。
    let mut linkcount = 0_u32;
    if fileattr & libc::ATTR_FILE_LINKCOUNT != 0 {
        linkcount = read_u32(record, offset)?;
        offset += 4;
    }

    let mut totalsize = 0_i64;
    if fileattr & libc::ATTR_FILE_TOTALSIZE != 0 {
        totalsize = read_i64(record, offset)?;
    }

    Some(Parsed {
        name: name?,
        objtype,
        devid,
        fileid,
        linkcount,
        totalsize,
        mtime,
    })
}

fn read_u32(buf: &[u8], offset: usize) -> Option<u32> {
    Some(u32::from_ne_bytes(
        buf.get(offset..offset.checked_add(4)?)?.try_into().ok()?,
    ))
}

fn read_i32(buf: &[u8], offset: usize) -> Option<i32> {
    read_u32(buf, offset).map(|value| value as i32)
}

fn read_u64(buf: &[u8], offset: usize) -> Option<u64> {
    Some(u64::from_ne_bytes(
        buf.get(offset..offset.checked_add(8)?)?.try_into().ok()?,
    ))
}

fn read_i64(buf: &[u8], offset: usize) -> Option<i64> {
    read_u64(buf, offset).map(|value| value as i64)
}

fn malformed_record() -> io::Error {
    io::Error::new(
        io::ErrorKind::InvalidData,
        "getattrlistbulk 返回的记录布局不符合预期",
    )
}

/// 目录 fd 的 RAII 包装：任何退出路径都会 close。
struct DirHandle {
    fd: libc::c_int,
}

impl DirHandle {
    fn open(path: &Path) -> io::Result<Self> {
        let c_path = CString::new(path.as_os_str().as_bytes()).map_err(|_| {
            io::Error::new(io::ErrorKind::InvalidInput, "路径包含 NUL 字节，无法打开")
        })?;
        // SAFETY: `c_path` 是以 NUL 结尾的合法 C 字符串；flags 是 open(2) 的合法组合。
        let fd = unsafe {
            libc::open(
                c_path.as_ptr(),
                libc::O_RDONLY | libc::O_DIRECTORY | libc::O_CLOEXEC,
            )
        };
        if fd < 0 {
            return Err(io::Error::last_os_error());
        }
        Ok(Self { fd })
    }

    fn raw(&self) -> libc::c_int {
        self.fd
    }
}

impl Drop for DirHandle {
    fn drop(&mut self) {
        // SAFETY: fd 由 open(2) 返回，且只在 Drop 里关闭一次。
        unsafe {
            libc::close(self.fd);
        }
    }
}

thread_local! {
    /// 每个 rayon 工作线程复用一块 64 KiB 缓冲区，避免每个目录都 mmap 一次。
    static ATTR_BUF: std::cell::RefCell<Vec<u8>> = std::cell::RefCell::new(vec![0_u8; ATTR_BUF_SIZE]);
}
