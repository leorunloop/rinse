//! 重复文件三级漏斗：体积分组、头尾 4 KiB 采样、BLAKE3 全量校验。
//!
//! 所有文件读取都经过 `open(O_NOFOLLOW)` + `fstat` 双重校验；`SF_DATALESS`
//! 永不读取，读取过程中每一块都检查取消令牌。

use std::collections::{BTreeMap, HashSet};
use std::ffi::CString;
use std::fs::File;
use std::io::{Read, Seek, SeekFrom};
use std::os::fd::FromRawFd;
use std::os::unix::ffi::OsStrExt;
use std::path::{Path, PathBuf};
use std::sync::Mutex;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::time::{Duration, Instant};

use rayon::prelude::*;
use rinse_core::space::{
    SpaceDuplicateCandidate, SpaceDuplicateHashGroup, SpaceDuplicateProgress, SpaceDuplicateStage,
};

/// 头尾采样块大小。
const SAMPLE_BYTES: usize = 4 * 1024;
/// 全量哈希读取块大小。
const FULL_HASH_BUFFER: usize = 64 * 1024;
/// `SF_DATALESS`（`sys/stat.h`）：iCloud/FileProvider 云端占位标记。
const SF_DATALESS: u32 = 0x4000_0000;

/// 一次查重的最终输出。
#[derive(Debug, Default)]
pub struct SpaceDuplicateScanOutput {
    /// 内容完全相同的组。
    pub groups: Vec<SpaceDuplicateHashGroup>,
    /// 是否被取消。
    pub cancelled: bool,
}

struct CheckedCandidate {
    node_id: u32,
    path: PathBuf,
    logical_bytes: u64,
    alloc_bytes: u64,
    device: u64,
    inode: u64,
    partial_hash: String,
    full_hash: Option<String>,
}

struct OpenFile {
    file: File,
    device: u64,
    inode: u64,
}

struct ProgressCounters {
    hashed_files: AtomicU64,
    bytes_hashed: AtomicU64,
}

impl Default for ProgressCounters {
    fn default() -> Self {
        Self {
            hashed_files: AtomicU64::new(0),
            bytes_hashed: AtomicU64::new(0),
        }
    }
}

struct ProgressReporter<'a> {
    started: Instant,
    last_emit: Instant,
    progress: SpaceDuplicateProgress,
    callback: &'a mut (dyn FnMut(SpaceDuplicateProgress) + Send),
}

/// 执行三级漏斗；单个文件失败只跳过，不中止整次查重。
pub fn find_space_duplicates<F>(
    candidates: &[SpaceDuplicateCandidate],
    cancel: &AtomicBool,
    on_progress: &mut F,
) -> SpaceDuplicateScanOutput
where
    F: FnMut(SpaceDuplicateProgress) + Send,
{
    let started = Instant::now();
    let progress = SpaceDuplicateProgress {
        candidates_count: u64::try_from(candidates.len()).unwrap_or(u64::MAX),
        ..SpaceDuplicateProgress::default()
    };
    let counters = ProgressCounters::default();
    let reporter = Mutex::new(ProgressReporter {
        started,
        last_emit: started,
        progress,
        callback: on_progress,
    });
    report_progress(&reporter, &counters, true);

    let mut by_size: BTreeMap<u64, Vec<&SpaceDuplicateCandidate>> = BTreeMap::new();
    for candidate in candidates {
        by_size
            .entry(candidate.logical_bytes)
            .or_default()
            .push(candidate);
    }
    let size_groups: Vec<Vec<&SpaceDuplicateCandidate>> = by_size
        .into_values()
        .filter(|group| group.len() >= 2)
        .collect();
    let candidates_count = size_groups.iter().map(Vec::len).sum::<usize>();
    if let Ok(mut reporter) = reporter.lock() {
        reporter.progress.candidates_count = u64::try_from(candidates_count).unwrap_or(u64::MAX);
    }
    begin_stage(
        &reporter,
        &counters,
        SpaceDuplicateStage::PartialHashing,
        u64::try_from(candidates_count).unwrap_or(u64::MAX),
        true,
    );
    if cancel.load(Ordering::Relaxed) {
        return SpaceDuplicateScanOutput {
            cancelled: true,
            ..SpaceDuplicateScanOutput::default()
        };
    }

    let checked = run_partial_stage(&size_groups, cancel, &reporter, &counters);
    report_progress(&reporter, &counters, true);
    if cancel.load(Ordering::Relaxed) {
        return SpaceDuplicateScanOutput {
            cancelled: true,
            ..SpaceDuplicateScanOutput::default()
        };
    }

    let (mut completed, needs_full) = collect_partial_completions(checked);
    if !needs_full.is_empty() {
        begin_stage(
            &reporter,
            &counters,
            SpaceDuplicateStage::FullHashing,
            u64::try_from(needs_full.len()).unwrap_or(u64::MAX),
            false,
        );
        let full_checked: Vec<CheckedCandidate> = needs_full
            .par_iter()
            .filter_map(|item| check_full(item, cancel, &reporter, &counters))
            .collect();
        report_progress(&reporter, &counters, true);
        let mut by_full: BTreeMap<(u64, String), Vec<CheckedCandidate>> = BTreeMap::new();
        for item in full_checked {
            if let Some(hash) = &item.full_hash {
                by_full
                    .entry((item.logical_bytes, hash.clone()))
                    .or_default()
                    .push(item);
            }
        }
        for ((_, hash), entries) in by_full {
            if entries.len() >= 2 {
                completed.push(hash_group(&hash, entries));
            }
        }
    }

    if cancel.load(Ordering::Relaxed) {
        return SpaceDuplicateScanOutput {
            cancelled: true,
            ..SpaceDuplicateScanOutput::default()
        };
    }
    completed.sort_by(|left, right| left.content_hash.cmp(&right.content_hash));
    if let Ok(mut reporter) = reporter.lock() {
        reporter.progress.stage = SpaceDuplicateStage::Finished;
        reporter.progress.groups_found = u32::try_from(completed.len()).unwrap_or(u32::MAX);
    }
    report_progress(&reporter, &counters, true);
    SpaceDuplicateScanOutput {
        groups: completed,
        cancelled: false,
    }
}

fn run_partial_stage(
    size_groups: &[Vec<&SpaceDuplicateCandidate>],
    cancel: &AtomicBool,
    reporter: &Mutex<ProgressReporter<'_>>,
    counters: &ProgressCounters,
) -> Vec<CheckedCandidate> {
    let checked: Vec<CheckedCandidate> = size_groups
        .par_iter()
        .flat_map_iter(|group| {
            group
                .iter()
                .filter_map(|candidate| check_candidate(candidate, cancel, reporter, counters))
        })
        .collect();
    dedupe_inodes(checked)
}

fn collect_partial_completions(
    checked: Vec<CheckedCandidate>,
) -> (Vec<SpaceDuplicateHashGroup>, Vec<CheckedCandidate>) {
    let mut partial_groups: BTreeMap<(u64, String), Vec<CheckedCandidate>> = BTreeMap::new();
    for item in checked {
        partial_groups
            .entry((item.logical_bytes, item.partial_hash.clone()))
            .or_default()
            .push(item);
    }
    let mut completed = Vec::new();
    let mut needs_full = Vec::new();
    for ((_logical_bytes, _), group) in partial_groups {
        if group.len() < 2 {
            continue;
        }
        let mut by_full: BTreeMap<String, Vec<CheckedCandidate>> = BTreeMap::new();
        for item in group {
            if let Some(hash) = &item.full_hash {
                by_full.entry(hash.clone()).or_default().push(item);
            } else {
                needs_full.push(item);
            }
        }
        for (hash, entries) in by_full {
            if entries.len() >= 2 {
                completed.push(hash_group(&hash, entries));
            }
        }
    }
    (completed, needs_full)
}

fn check_candidate(
    candidate: &SpaceDuplicateCandidate,
    cancel: &AtomicBool,
    reporter: &Mutex<ProgressReporter<'_>>,
    counters: &ProgressCounters,
) -> Option<CheckedCandidate> {
    if cancel.load(Ordering::Relaxed) {
        return None;
    }
    let opened = open_regular_local_file(&candidate.path, candidate.logical_bytes).ok()?;
    let (partial_hash, full_hash) = if candidate.logical_bytes <= 8192 {
        let full = full_hash(opened.file, cancel, counters)?;
        (full.clone(), Some(full))
    } else {
        (partial_hash(opened.file, counters).ok()?, None)
    };
    counters.hashed_files.fetch_add(1, Ordering::Relaxed);
    report_progress(reporter, counters, false);
    Some(CheckedCandidate {
        node_id: candidate.node_id,
        path: candidate.path.clone(),
        logical_bytes: candidate.logical_bytes,
        alloc_bytes: candidate.alloc_bytes,
        device: opened.device,
        inode: opened.inode,
        partial_hash,
        full_hash,
    })
}

fn check_full(
    item: &CheckedCandidate,
    cancel: &AtomicBool,
    reporter: &Mutex<ProgressReporter<'_>>,
    counters: &ProgressCounters,
) -> Option<CheckedCandidate> {
    if cancel.load(Ordering::Relaxed) {
        return None;
    }
    let opened = open_regular_local_file(&item.path, item.logical_bytes).ok()?;
    if opened.device != item.device || opened.inode != item.inode {
        return None;
    }
    let full_hash = full_hash(opened.file, cancel, counters)?;
    counters.hashed_files.fetch_add(1, Ordering::Relaxed);
    report_progress(reporter, counters, false);
    Some(CheckedCandidate {
        node_id: item.node_id,
        path: item.path.clone(),
        logical_bytes: item.logical_bytes,
        alloc_bytes: item.alloc_bytes,
        device: item.device,
        inode: item.inode,
        partial_hash: item.partial_hash.clone(),
        full_hash: Some(full_hash),
    })
}

fn dedupe_inodes(items: Vec<CheckedCandidate>) -> Vec<CheckedCandidate> {
    let mut seen = HashSet::new();
    items
        .into_iter()
        .filter(|item| seen.insert((item.device, item.inode)))
        .collect()
}

fn hash_group(hash: &str, entries: Vec<CheckedCandidate>) -> SpaceDuplicateHashGroup {
    SpaceDuplicateHashGroup {
        content_hash: hash.to_owned(),
        node_ids: entries.into_iter().map(|entry| entry.node_id).collect(),
    }
}

fn open_regular_local_file(path: &Path, expected: u64) -> Result<OpenFile, ()> {
    let c_path = CString::new(path.as_os_str().as_bytes()).map_err(|_| ())?;
    // SAFETY: `c_path` 是有效的 NUL 结尾字符串；open 只读取它，不保留指针。
    let fd = unsafe {
        libc::open(
            c_path.as_ptr(),
            libc::O_RDONLY | libc::O_NOFOLLOW | libc::O_NONBLOCK | libc::O_CLOEXEC,
        )
    };
    if fd < 0 {
        return Err(());
    }
    // SAFETY: fd 是本进程刚打开、唯一拥有的文件描述符，交给 File 负责关闭。
    let file = unsafe { File::from_raw_fd(fd) };
    // SAFETY: stat 是全零可写的 POD；fstat 成功时填满。
    let mut stat: libc::stat = unsafe { std::mem::zeroed() };
    // SAFETY: file 的 fd 有效；stat 指针有效且可写。
    if unsafe { libc::fstat(fd, &mut stat) } != 0 {
        return Err(());
    }
    // SAFETY: st_mode 是 fstat 返回的普通字段。
    if stat.st_mode & libc::S_IFMT != libc::S_IFREG {
        return Err(());
    }
    // SAFETY: st_flags 是 fstat 返回的普通字段。
    if stat.st_flags & SF_DATALESS != 0 {
        return Err(());
    }
    let size = u64::try_from(stat.st_size).map_err(|_| ())?;
    if size != expected {
        return Err(());
    }
    Ok(OpenFile {
        file,
        device: u64::try_from(stat.st_dev).unwrap_or(0),
        inode: stat.st_ino,
    })
}

fn partial_hash(mut file: File, counters: &ProgressCounters) -> std::io::Result<String> {
    let mut head = [0_u8; SAMPLE_BYTES];
    file.read_exact(&mut head)?;
    let offset = i64::try_from(SAMPLE_BYTES).unwrap_or(i64::MAX);
    file.seek(SeekFrom::End(-offset))?;
    let mut tail = [0_u8; SAMPLE_BYTES];
    file.read_exact(&mut tail)?;
    let mut hasher = blake3::Hasher::new();
    hasher.update(&head);
    hasher.update(&tail);
    counters.bytes_hashed.fetch_add(
        u64::try_from(SAMPLE_BYTES * 2).unwrap_or(u64::MAX),
        Ordering::Relaxed,
    );
    Ok(hasher.finalize().to_hex().to_string())
}

fn full_hash(mut file: File, cancel: &AtomicBool, counters: &ProgressCounters) -> Option<String> {
    let mut hasher = blake3::Hasher::new();
    let mut buffer = vec![0_u8; FULL_HASH_BUFFER];
    loop {
        if cancel.load(Ordering::Relaxed) {
            return None;
        }
        let read = file.read(&mut buffer).ok()?;
        if read == 0 {
            break;
        }
        counters
            .bytes_hashed
            .fetch_add(u64::try_from(read).unwrap_or(u64::MAX), Ordering::Relaxed);
        hasher.update(buffer.get(..read)?);
    }
    Some(hasher.finalize().to_hex().to_string())
}

fn begin_stage(
    reporter: &Mutex<ProgressReporter<'_>>,
    counters: &ProgressCounters,
    stage: SpaceDuplicateStage,
    total: u64,
    reset_bytes: bool,
) {
    counters.hashed_files.store(0, Ordering::Relaxed);
    if reset_bytes {
        counters.bytes_hashed.store(0, Ordering::Relaxed);
    }
    if let Ok(mut reporter) = reporter.lock() {
        reporter.progress.stage = stage;
        reporter.progress.total_to_hash = total;
    }
    report_progress(reporter, counters, true);
}

fn report_progress(
    reporter: &Mutex<ProgressReporter<'_>>,
    counters: &ProgressCounters,
    force: bool,
) {
    let Ok(mut reporter) = reporter.lock() else {
        return;
    };
    if !force && reporter.last_emit.elapsed() < Duration::from_millis(100) {
        return;
    }
    reporter.progress.hashed_files = counters.hashed_files.load(Ordering::Relaxed);
    reporter.progress.bytes_hashed = counters.bytes_hashed.load(Ordering::Relaxed);
    reporter.progress.elapsed_ms = elapsed_ms(reporter.started);
    let progress = reporter.progress.clone();
    (reporter.callback)(progress);
    reporter.last_emit = Instant::now();
}

fn elapsed_ms(started: Instant) -> u64 {
    u64::try_from(started.elapsed().as_millis()).unwrap_or(u64::MAX)
}
