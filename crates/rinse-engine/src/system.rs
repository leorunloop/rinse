//! 系统读数与卸载残留的用例：统一校验扫描根，再交给平台层采集。

use std::path::{Path, PathBuf};
use std::time::Duration;

use rinse_core::{MemoryReport, StatusReport, UninstallReport};
use rinse_macos::{CpuSampler, PlatformError};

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

/// 带 CPU 的连续采样器：每次采样的 CPU 使用率是「距上一次采样」这段窗口内的。
///
/// 给按固定节奏轮询的界面用。它自己不睡眠、不计时，节奏由调用方控制；
/// 调用方也要保证不并发调用同一个采样器，否则窗口会互相错位。
#[derive(Debug)]
pub struct LiveSampler {
    cpu: CpuSampler,
}

impl LiveSampler {
    /// `expected_interval` 是调用方打算采样的节奏，用来识别「隔了太久」的样本
    /// （系统睡眠或进程被挂起），那样的样本会被丢弃。
    #[must_use]
    pub fn new(expected_interval: Duration) -> Self {
        Self {
            cpu: CpuSampler::new(expected_interval),
        }
    }

    /// 采一次。
    ///
    /// CPU 读不到不会让整次采样失败：磁盘与内存照常返回，`cpu` 为 `None`。
    pub fn sample(&mut self, home: &Path) -> Result<LiveSample, EngineError> {
        ensure_absolute_home(home)?;
        let mut report = rinse_macos::status_for(home)?;
        let cpu_error = match self.cpu.sample() {
            Ok(cpu) => {
                report.cpu = cpu;
                None
            }
            Err(err) => Some(err),
        };
        Ok(LiveSample { report, cpu_error })
    }
}
