//! 系统读数与卸载残留的用例：统一校验扫描根，再交给平台层采集。

use std::path::{Path, PathBuf};
use std::time::{Duration, Instant};

use rinse_core::memory_drain::{MemoryDrainSnapshotReport, MemoryTrendTracker};
use rinse_core::{
    DiskIoStat, DiskIoTotals, MemoryReport, NetworkStat, NetworkTotals, StatusReport,
    UninstallReport, unix_now,
};
use rinse_macos::{CpuSampler, PlatformError, ProcessSampler, disk_io_totals, network_totals};

use crate::error::{EngineError, ensure_absolute_home};

/// CPU 采样窗口的下限：再短 tick 太少，百分比的量化误差大到不能看。
pub const MIN_CPU_WINDOW: Duration = rinse_macos::cpu::MIN_WINDOW;

/// 当前用户的扫描根：`RINSE_HOME` 优先，其次 `$HOME`。
#[must_use]
pub fn current_home() -> PathBuf {
    rinse_macos::home()
}

/// 瞬时系统状态：磁盘、内存与 swap、完全磁盘访问。
///
/// 不采样 CPU，报告里的 `cpu` 恒为 `None`——那表示「没采样」，不是 0%。
pub fn status(home: &Path) -> Result<StatusReport, EngineError> {
    ensure_absolute_home(home)?;
    Ok(rinse_macos::status_for(home)?)
}

/// 同 [`status`]，但先阻塞 `window`（不得短于 [`MIN_CPU_WINDOW`]）采一次 CPU。
pub fn status_with_cpu(home: &Path, window: Duration) -> Result<StatusReport, EngineError> {
    ensure_absolute_home(home)?;
    Ok(rinse_macos::status_with_cpu(home, window)?)
}

/// 内存与 swap 报告。只报告，不释放。
pub fn memory_report() -> Result<MemoryReport, EngineError> {
    Ok(rinse_macos::memory_report()?)
}

/// 卸载残留报告要查的应用。
#[derive(Debug, Clone, Copy)]
pub enum UninstallTarget<'a> {
    /// 只知道 bundle id：报告里没有应用本体信息。
    BundleId(&'a str),
    /// 给了 `.app` 路径：从它的 `Info.plist` 读出 bundle id、名称与版本。
    App(&'a Path),
}

/// 卸载残留报告：在扫描根之内按 bundle id 精确匹配残留位置。只发现，不删除。
pub fn uninstall_report(
    target: UninstallTarget<'_>,
    home: &Path,
) -> Result<UninstallReport, EngineError> {
    ensure_absolute_home(home)?;
    match target {
        UninstallTarget::BundleId(bundle_id) => {
            Ok(rinse_macos::uninstall_report_for_id(bundle_id, home))
        }
        UninstallTarget::App(app) => Ok(rinse_macos::uninstall_report_for_app(app, home)?),
    }
}

/// 一次连续采样的结果。
#[derive(Debug)]
pub struct LiveSample {
    /// 系统状态。`cpu` 为 `None` 表示这次没有可用的 CPU 读数，界面应显示「—」而不是 0%。
    pub report: StatusReport,
    /// `cpu` 为 `None` 的原因是读取失败时，这里是那个错误；
    /// 属于正常情形（首次采样、间隔太短或太长）时为 `None`。只供诊断。
    pub cpu_error: Option<PlatformError>,
}

/// 超过期望采样窗口 3 倍时视为系统休眠/挂起，清空上一帧吞吐率基线。
const STALE_FACTOR: u32 = 3;

/// 带 CPU、按核负载、网络/磁盘实时吞吐与 Top 进程的连续采样器。
///
/// 给按固定节奏轮询的界面用。它自己不睡眠、不计时，节奏由调用方控制；
/// 调用方也要保证不并发调用同一个采样器，否则窗口会互相错位。
#[derive(Debug)]
pub struct LiveSampler {
    window: Duration,
    cpu: CpuSampler,
    processes: ProcessSampler,
    prev_net: Option<(NetworkTotals, Instant)>,
    prev_disk_io: Option<(DiskIoTotals, Instant)>,
    /// 进程组足迹趋势：10 秒一帧，只在内存里。
    trend: MemoryTrendTracker,
}

impl LiveSampler {
    /// `expected_interval` 是调用方打算采样的节奏，用来识别「隔了太久」的样本
    /// （系统睡眠或进程被挂起），那样的样本会被丢弃。
    #[must_use]
    pub fn new(expected_interval: Duration) -> Self {
        Self {
            window: expected_interval.max(MIN_CPU_WINDOW),
            cpu: CpuSampler::new(expected_interval),
            processes: ProcessSampler::new(expected_interval),
            prev_net: None,
            prev_disk_io: None,
            trend: MemoryTrendTracker::new(),
        }
    }

    /// 采一次。
    ///
    /// CPU 读不到不会让整次采样失败：磁盘、内存、网络、电源与进程榜单照常返回，`cpu` 为 `None`。
    pub fn sample(&mut self, home: &Path) -> Result<LiveSample, EngineError> {
        ensure_absolute_home(home)?;
        let mut report = rinse_macos::status_for(home)?;
        let cpu_error = match self.cpu.sample_with_cores() {
            Ok((cpu, core_usages)) => {
                report.cpu = cpu;
                report.cpu_cores_percent = core_usages;
                None
            }
            Err(err) => Some(err),
        };

        let now = Instant::now();
        let cur_net = network_totals();
        let (net_stat, net_keep_prev) = sample_throughput(
            self.prev_net,
            cur_net,
            now,
            self.window,
            NetworkStat::between,
        );
        report.network = Some(net_stat);
        if net_keep_prev {
            self.prev_net = Some((cur_net, now));
        }

        let cur_disk_io = disk_io_totals();
        let (disk_io_stat, disk_keep_prev) = sample_throughput(
            self.prev_disk_io,
            cur_disk_io,
            now,
            self.window,
            DiskIoStat::between,
        );
        report.disk_io = Some(disk_io_stat);
        if disk_keep_prev {
            self.prev_disk_io = Some((cur_disk_io, now));
        }

        let (top_cpu, top_memory, raw) = self.processes.sample_with_raw();
        report.top_cpu_processes = top_cpu;
        report.top_memory_processes = top_memory;

        // 趋势每 10 秒记一帧：九成的 1 Hz 采样直接跳过；命中时直接消费本帧的进程读数，
        // 不再重新枚举一遍全量进程。趋势帧本身不需要 growth（还没有下一帧可比）。
        let now_unix = unix_now();
        if self.trend.should_record(now_unix) {
            let groups = rinse_macos::collect_memory_groups_from_raw(&raw, None);
            self.trend.record(now_unix, &groups);
        }
        Ok(LiveSample { report, cpu_error })
    }

    /// 内存足迹趋势（只读视图）：给内存释放面板复用 30 分钟窗口。
    #[must_use]
    pub fn trend(&self) -> &MemoryTrendTracker {
        &self.trend
    }

    /// 基于当前趋势生成内存释放报告（会先补一帧最新快照，保证数字是新读的）。
    ///
    /// 只读，因此不需要 `&mut self`。
    pub fn memory_drain_snapshot(&self) -> Result<MemoryDrainSnapshotReport, EngineError> {
        crate::memory::memory_drain_snapshot(Some(&self.trend))
    }
}

fn sample_throughput<T: Copy, R>(
    previous: Option<(T, Instant)>,
    current: T,
    now: Instant,
    window: Duration,
    compute: impl FnOnce(Option<T>, T, u64) -> R,
) -> (R, bool) {
    let Some((prev_val, prev_at)) = previous else {
        return (compute(None, current, 0), true);
    };
    let elapsed = now.saturating_duration_since(prev_at);
    if elapsed > window * STALE_FACTOR {
        return (compute(None, current, 0), true);
    }
    if elapsed < MIN_CPU_WINDOW {
        return (compute(None, current, 0), false);
    }
    let elapsed_ms = u64::try_from(elapsed.as_millis()).unwrap_or(u64::MAX);
    (compute(Some(prev_val), current, elapsed_ms), true)
}
