//! 快遍历：`open(O_RDONLY|O_DIRECTORY|O_CLOEXEC)` + `getattrlistbulk(2)` + rayon。
//!
//! 相比 `readdir` + 逐条 `lstat`（`du` / `find` / `walkdir` 的做法），这里一次系统调用
//! 就能拿到一批条目连同名字、类型、大小、链接数与修改时间，系统调用次数从
//! 「每个条目一次 `lstat`」降到「每个目录 1 + ⌈条目数 / 每批条数⌉ 次 `getattrlistbulk`」。
//!
//! # 与 `PortableWalker` 的共同语义
//!
//! 1. 不跟随符号链接：符号链接条目直接跳过，不计入 `files` / `bytes`；
//! 2. `nlink > 1` 的文件按 `(设备号, 文件号)` 去重，同一份数据只计一次；
//! 3. 子项设备号与根不同即停止下降（跨设备边界，外接盘/网络卷不进统计）；
//! 4. 到达 `max_seconds` 时停止提交新目录，已完成部分照常返回，`partial = true`；
//! 5. 不可读目录记入 `unreadable_dirs` 与 `warnings`，不返回 `Err` 让整次扫描失败；
//! 6. `children` 排序后返回，保证同样的输入产出同样的 JSON。
//!
//! # 模块划分
//!
//! - `record`：向内核请求哪些属性、返回的记录怎么解析；
//! - `dir`：读一个目录并把子目录交给 rayon 并行下探；
//! - `context`：一次遍历里各线程共享的状态（时间预算、硬链接去重、不可读计数、进度）。

mod context;
mod dir;
pub(crate) mod record;

use std::io;
use std::os::unix::fs::MetadataExt;
use std::path::Path;
use std::time::Instant;

use rinse_core::{WalkError, WalkOptions, WalkSummary, Walker, WalkerKind};

use self::context::WalkContext;
use crate::walk_common::{WalkEnd, WalkRoot, classify_root, io_error};

/// macOS 快遍历实现。
///
/// [`WalkOptions::progress`] 为真时，每 200 ms 向 stderr 输出一行进度。
#[derive(Debug, Default, Clone, Copy)]
pub struct FastWalker;

impl Walker for FastWalker {
    fn walk(&self, root: &Path, opts: &WalkOptions) -> Result<WalkSummary, WalkError> {
        let start = Instant::now();
        let root_meta = match classify_root(root, WalkerKind::Fast, start)? {
            WalkRoot::Directory(meta) => meta,
            WalkRoot::Settled(summary) => return Ok(summary),
        };

        let ctx = WalkContext::new(root_meta.dev(), opts, start);
        let totals = match dir::scan_dir(&ctx, root, 0, true) {
            Ok(totals) => totals,
            // 判定之后、打开之前目录被删掉：与「一开始就不存在」同样处理。
            Err(err) if err.kind() == io::ErrorKind::NotFound => {
                return Ok(WalkSummary::empty(root, WalkerKind::Fast));
            }
            Err(source) => return Err(io_error(root, source)),
        };

        Ok(totals.into_summary(WalkEnd {
            root,
            walker: WalkerKind::Fast,
            start,
            unreadable_dirs: ctx.unreadable_dirs(),
            warnings: ctx.take_warnings(),
            partial: ctx.is_partial(),
        }))
    }

    fn kind(&self) -> WalkerKind {
        WalkerKind::Fast
    }
}
