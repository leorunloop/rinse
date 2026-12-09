//! 全量进程内存快照：`.app` 聚合、系统保护隔离与磁盘 I/O 活跃判定。
//!
//! 只读：`libproc` 取足迹、`Info.plist` 取包信息、进程内静态基线算 I/O 速率，
//! 不写盘、不发信号、不起子进程。诊断逻辑本身在 `rinse_core::memory_drain`，
//! 这里只负责把平台读数凑成它要的 [`RawProcessSample`]。

use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::sync::Mutex;
use std::time::{Duration, Instant};

use rinse_core::memory_drain::{
    MemoryDiagnosisSnapshot, MemoryProcessGroup, MemoryTrendTracker, RawProcessSample,
    aggregate_process_groups, attach_growth,
};

use crate::bundles::{BundleInfo, bundle_info, self_bundle_path};
use crate::error::PlatformError;
use crate::processes::{RawProcess, collect_raw_processes};
use crate::stats::memory_report;

/// 判定「高磁盘 I/O 活跃」的阈值：每组每秒 10 MB。
const DISK_IO_ACTIVE_BYTES_PER_SECOND: u64 = 10 * 1024 * 1024;
/// 小于这个窗口的两次快照算不出可信速率，直接放弃本次判定。
const MIN_IO_WINDOW: Duration = Duration::from_millis(500);
/// 基线过期时间：超过它视为没有历史基线（面板关了很久后再打开）。
const BASELINE_MAX_AGE: Duration = Duration::from_secs(30);

/// 磁盘 I/O 的进程内基线：上一次快照的时刻与每个 PID 的累计字节。
#[derive(Debug, Default)]
pub struct MemoryDiskIoBaseline {
    /// 上次采样时刻。
    at: Option<Instant>,
    /// `pid -> (启动时刻, 累计读, 累计写)`；启动时刻用于识别 PID 复用。
    per_pid: HashMap<i32, (u64, u64, u64)>,
}

impl MemoryDiskIoBaseline {
    /// 用当前样本刷新基线，并给出每个 PID 是否处于高 I/O 活跃。
    fn evaluate(&mut self, now: Instant, raw: &[RawProcess]) -> HashMap<i32, bool> {
        let mut active: HashMap<i32, bool> = HashMap::new();
        let previous_at = self.at.filter(|at| {
            let elapsed = now.saturating_duration_since(*at);
            elapsed >= MIN_IO_WINDOW && elapsed <= BASELINE_MAX_AGE
        });
        if let Some(before) = previous_at {
            let elapsed = now.saturating_duration_since(before).as_secs_f64();
            for process in raw {
                let Some((started, read, written)) = self.per_pid.get(&process.pid) else {
                    continue;
                };
                if *started != process.started_unix {
                    continue;
                }
                let delta = process
                    .disk_read_bytes
                    .saturating_sub(*read)
                    .saturating_add(process.disk_written_bytes.saturating_sub(*written));
                let bytes_per_second = delta as f64 / elapsed;
                active.insert(
                    process.pid,
                    bytes_per_second >= DISK_IO_ACTIVE_BYTES_PER_SECOND as f64,
                );
            }
        } else {
            // 没有可信基线：保守填 false，绝不猜测「刚刚很忙」。
            self.at = Some(now);
        }
        self.per_pid = raw
            .iter()
            .map(|process| {
                (
                    process.pid,
                    (
                        process.started_unix,
                        process.disk_read_bytes,
                        process.disk_written_bytes,
                    ),
                )
            })
            .collect();
        self.at = Some(now);
        active
    }
}

/// 进程内共享的 I/O 基线：同一时刻只有一个快照在跑，锁竞争可以忽略。
static DISK_IO: Mutex<Option<MemoryDiskIoBaseline>> = Mutex::new(None);

/// 采集一份内存诊断快照（含内存读数与分组）。
///
/// 不检查 `home`：这里只读系统级进程信息，与允许域无关。
pub fn memory_snapshot() -> Result<MemoryDiagnosisSnapshot, PlatformError> {
    memory_snapshot_with(None)
}

/// 同 [`memory_snapshot`]，但可带上已有的趋势缓冲以填充增长信号。
pub fn memory_snapshot_with(
    trend: Option<&MemoryTrendTracker>,
) -> Result<MemoryDiagnosisSnapshot, PlatformError> {
    let memory = memory_report()?.memory;
    let groups = collect_memory_groups(trend)?;
    Ok(MemoryDiagnosisSnapshot { memory, groups })
}

/// 只采集分组（不读系统内存读数）：给 1 Hz 采样器做 10 秒一帧的趋势记录。
pub fn collect_memory_groups(
    trend: Option<&MemoryTrendTracker>,
) -> Result<Vec<MemoryProcessGroup>, PlatformError> {
    let raw = collect_raw_processes();
    let mut baseline = DISK_IO
        .lock()
        .unwrap_or_else(std::sync::PoisonError::into_inner);
    let disk_active = baseline
        .get_or_insert_with(MemoryDiskIoBaseline::default)
        .evaluate(Instant::now(), &raw);
    drop(baseline);

    let self_bundle_id = self_bundle_id();
    let samples = to_samples(&raw, &disk_active);
    let mut groups = aggregate_process_groups(&samples, current_pid(), self_bundle_id.as_deref());
    attach_growth(&mut groups, trend);
    Ok(groups)
}

/// 当前进程 PID（换算失败时返回 0，等价于「不排除任何进程」）。
fn current_pid() -> i32 {
    i32::try_from(std::process::id()).unwrap_or(0)
}

/// Rinse 自身的 Bundle ID。
fn self_bundle_id() -> Option<String> {
    let path = self_bundle_path()?;
    bundle_info(&path).ok().map(|info| info.id)
}

/// 把 `libproc` 读数补上 `.app` 归属，转成 core 的样本结构。
fn to_samples(raw: &[RawProcess], disk_active: &HashMap<i32, bool>) -> Vec<RawProcessSample> {
    // 先解析出每个进程所属的 `.app`，再按包去重读 `Info.plist`：
    // 同一应用的十几个进程只读一次 plist。
    let apps: Vec<Option<PathBuf>> = raw
        .iter()
        .map(|process| {
            process
                .executable_path
                .as_deref()
                .and_then(app_bundle_ancestor)
        })
        .collect();
    let mut cache: HashMap<PathBuf, Option<BundleInfo>> = HashMap::new();
    for app in apps.iter().flatten() {
        cache
            .entry(app.clone())
            .or_insert_with(|| bundle_info(app).ok());
    }

    raw.iter()
        .zip(&apps)
        .map(|(process, app)| {
            let bundle = app
                .as_ref()
                .and_then(|path| cache.get(path))
                .and_then(Option::as_ref);
            RawProcessSample {
                pid: process.pid,
                ppid: process.ppid,
                uid: process.uid,
                name: process.name.clone(),
                executable_path: process
                    .executable_path
                    .as_ref()
                    .map(|path| path.to_string_lossy().into_owned()),
                bundle_id: bundle.map(|info| info.id.clone()),
                bundle_path: bundle.map(|info| info.path.to_string_lossy().into_owned()),
                bundle_name: bundle.map(|info| info.name.clone()),
                footprint_bytes: process.memory_bytes,
                footprint_exact: process.footprint_exact,
                cpu_percent: None,
                disk_io_active: disk_active.get(&process.pid).copied().unwrap_or(false),
            }
        })
        .collect()
}

/// 可执行文件所在的**最外层** `.app` 包。
///
/// 取最外层而不是最内层：Electron / Chromium 的 Helper 往往自带一个嵌套
/// `Xxx Helper.app`（有自己的 Bundle ID），按最内层归组会把一个应用拆成好几行；
/// 活动监视器里用户看到的也是「Code」而非「Code Helper (Renderer)」。
fn app_bundle_ancestor(path: &Path) -> Option<PathBuf> {
    path.ancestors()
        .filter(|candidate| candidate.extension().is_some_and(|ext| ext == "app"))
        .last()
        .map(Path::to_path_buf)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn real_snapshot_never_panics_and_protects_itself() {
        let snapshot = memory_snapshot().expect("真实采集不应失败");
        assert!(!snapshot.groups.is_empty(), "至少要有当前测试进程自己");
        let own_pid = current_pid();
        let own = snapshot
            .groups
            .iter()
            .find(|group| group.pids.contains(&own_pid))
            .expect("测试进程自己必须出现在分组里");
        assert!(own.protected, "Rinse 自身必须被标记为受保护");
        assert!(own.protected_reason.is_some(), "受保护必须给出原因");
    }

    #[test]
    fn baseline_needs_two_samples_before_flagging_io() {
        let mut baseline = MemoryDiskIoBaseline::default();
        let now = Instant::now();
        let first = baseline.evaluate(now, &[]);
        assert!(first.is_empty(), "没有基线时不得猜测活跃");
        let second = baseline.evaluate(now + Duration::from_secs(1), &[]);
        assert!(second.is_empty());
    }
}
