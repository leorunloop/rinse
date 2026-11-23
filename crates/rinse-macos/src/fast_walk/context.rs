//! 一次遍历里各线程共享的状态：并行子任务只读它，计数器用原子变量。

use std::collections::HashSet;
use std::path::Path;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Mutex, MutexGuard, PoisonError};
use std::time::{Duration, Instant};

use rinse_core::WalkOptions;

use crate::walk_common::push_warning;

/// 进度上报间隔（毫秒）。
const PROGRESS_INTERVAL_MS: u64 = 200;

/// 一次遍历的共享上下文。
pub(super) struct WalkContext {
    /// 根目录所在设备；表示法与 `MetadataExt::dev` 一致。
    root_device: u64,
    max_depth: Option<usize>,
    deadline: Option<Instant>,
    start: Instant,
    /// 时间预算是否已到；置位后各线程只做收尾。
    stop: AtomicBool,
    unreadable: AtomicU64,
    warnings: Mutex<Vec<String>>,
    /// 已经计过数的硬链接 `(设备号, 文件号)`。
    hardlinks: Mutex<HashSet<(u64, u64)>>,
    /// 只有请求了进度输出时才有；不请求就不为它付原子操作的开销。
    progress: Option<ProgressCounters>,
}

/// 进度输出用的累计量。只影响 stderr 上的进度行，不参与结果。
#[derive(Default)]
struct ProgressCounters {
    files: AtomicU64,
    dirs: AtomicU64,
    bytes: AtomicU64,
    last_report_ms: AtomicU64,
}

impl WalkContext {
    pub(super) fn new(root_device: u64, opts: &WalkOptions, start: Instant) -> Self {
        Self {
            root_device,
            max_depth: opts.max_depth,
            deadline: opts
                .max_seconds
                .map(|seconds| start + Duration::from_secs(seconds)),
            start,
            stop: AtomicBool::new(false),
            unreadable: AtomicU64::new(0),
            warnings: Mutex::new(Vec::new()),
            hardlinks: Mutex::new(HashSet::new()),
            progress: opts.progress.then(ProgressCounters::default),
        }
    }

    /// 该深度上的目录是否需要枚举其条目。
    ///
    /// 与 `walkdir::WalkDir::max_depth` 对齐：根目录是深度 0，`max_depth = 0` 时只返回根。
    pub(super) fn should_enumerate(&self, depth: usize) -> bool {
        self.max_depth.is_none_or(|max| depth < max)
    }

    /// 该设备号是否就是根目录所在的设备。
    pub(super) fn is_root_device(&self, device: u64) -> bool {
        device == self.root_device
    }

    /// 时间预算是否已到。到点后置 `stop`，后续只做收尾。
    pub(super) fn is_expired(&self) -> bool {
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

    /// 本次遍历是否因时间预算提前收尾。
    pub(super) fn is_partial(&self) -> bool {
        self.stop.load(Ordering::Relaxed)
    }

    pub(super) fn unreadable_dirs(&self) -> u64 {
        self.unreadable.load(Ordering::Relaxed)
    }

    /// 取走已记录的告警。
    pub(super) fn take_warnings(&self) -> Vec<String> {
        std::mem::take(&mut *self.lock_warnings())
    }

    /// 记一个读不到（或读不完）的目录。
    pub(super) fn note_unreadable(&self, path: &Path, detail: &str) {
        self.unreadable.fetch_add(1, Ordering::Relaxed);
        push_warning(&mut self.lock_warnings(), path, detail);
    }

    /// 返回 `true` 表示这份硬链接数据第一次被看见（应当计入统计）。
    pub(super) fn is_first_hardlink(&self, device: u64, file_id: u64) -> bool {
        self.hardlinks
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .insert((device, file_id))
    }

    /// 进度累计：一个被计入的文件。
    pub(super) fn note_file_progress(&self, bytes: u64) {
        if let Some(progress) = &self.progress {
            progress.files.fetch_add(1, Ordering::Relaxed);
            progress.bytes.fetch_add(bytes, Ordering::Relaxed);
        }
    }

    /// 进度累计：一个目录。
    pub(super) fn note_dir_progress(&self) {
        if let Some(progress) = &self.progress {
            progress.dirs.fetch_add(1, Ordering::Relaxed);
        }
    }

    /// 请求了进度输出时，每 200 ms 最多向 stderr 打印一行。
    ///
    /// 多线程用 CAS 保证同一个时间片只有一个线程输出。
    pub(super) fn maybe_report_progress(&self) {
        let Some(progress) = &self.progress else {
            return;
        };
        let now_ms = u64::try_from(self.start.elapsed().as_millis()).unwrap_or(u64::MAX);
        let last = progress.last_report_ms.load(Ordering::Relaxed);
        if now_ms.saturating_sub(last) < PROGRESS_INTERVAL_MS {
            return;
        }
        if progress
            .last_report_ms
            .compare_exchange(last, now_ms, Ordering::Relaxed, Ordering::Relaxed)
            .is_err()
        {
            return;
        }
        let files = progress.files.load(Ordering::Relaxed);
        let dirs = progress.dirs.load(Ordering::Relaxed);
        let bytes = progress.bytes.load(Ordering::Relaxed);
        print_progress_line(&format!(
            "[rinse] 进度 files={files} dirs={dirs} bytes={bytes} elapsed={now_ms}ms"
        ));
    }

    fn lock_warnings(&self) -> MutexGuard<'_, Vec<String>> {
        self.warnings.lock().unwrap_or_else(PoisonError::into_inner)
    }
}

#[expect(
    clippy::print_stderr,
    reason = "进度行是调用方通过 WalkOptions::progress 显式要求的输出，不是诊断信息"
)]
fn print_progress_line(line: &str) {
    eprintln!("{line}");
}
