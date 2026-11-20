//! CPU 负载采集：`host_statistics(HOST_CPU_LOAD_INFO)` 的累计 tick。
//!
//! 为什么不用 `sysctl kern.cp_time`：**macOS 27 上这个 OID 已经不存在**
//! （`sysctl: unknown oid 'kern.cp_time'`），只有 Mach 接口还能拿到 tick。
//!
//! 口径（见 `docs/phase1-system-scan-analysis.md` §D1）：
//! - tick 是累计值、`u32`、100 Hz/核，10 核满载约 1000 ticks/s，即 **约 49.7 天回绕一次**，
//!   差分一律在 [`rinse_core::CpuStat::between`] 里用 `wrapping_sub` 做；
//! - 窗口至少 [`MIN_WINDOW`]（250 ms 只有 250 ticks，量化误差 0.4%，不能用来报百分比）；
//! - 两次采样之间若墙钟差超过 3 倍窗口，视为睡眠/唤醒或进程被挂起，丢弃这一次；
//! - 窗口短于 [`MIN_WINDOW`] 时**丢弃样本但不重置基准**，让下一次窗口变长，
//!   否则用户在两次 tick 之间点一下「重新读取」就会得到噪声很大的百分比。
//!
//! 另提供 [`per_core_usage`]：按核给出占用，用来验证「聚合百分比 = 各核平均」，
//! 也是排查「为什么 CPU 看起来不准」的工具（例如只有 2 个核在跑，平均自然只有 20%）。

use std::time::{Duration, Instant};

use rinse_core::{CpuStat, CpuTicks};

use crate::PlatformError;

/// 允许的最小采样窗口。低于这个值时量化误差会超过 0.2%。
pub const MIN_WINDOW: Duration = Duration::from_millis(500);

/// 窗口噪声阈值：实际间隔超过目标窗口 3 倍时丢弃样本（睡眠/唤醒）。
const STALE_FACTOR: u32 = 3;

/// 读一次累计 tick（只读）。
#[allow(deprecated)] // mach_host_self 被标记 deprecated，但它就是 host_statistics 要的端口。
pub fn cpu_ticks() -> Result<CpuTicks, PlatformError> {
    let mut load: libc::host_cpu_load_info = {
        // SAFETY: host_cpu_load_info 是 POD，全零初始化合法。
        unsafe { std::mem::zeroed() }
    };
    let mut count = libc::HOST_CPU_LOAD_INFO_COUNT;
    // SAFETY: `mach_host_self()` 返回本进程的 host 端口；`load` 是 host_cpu_load_info，
    // `count` 用内核约定的常量，调用后由内核回写实际数量。
    let kr = unsafe {
        libc::host_statistics(
            libc::mach_host_self(),
            libc::HOST_CPU_LOAD_INFO,
            (&raw mut load).cast(),
            &mut count,
        )
    };
    if kr != libc::KERN_SUCCESS {
        return Err(PlatformError::Other(format!(
            "host_statistics(HOST_CPU_LOAD_INFO) 失败：kern_return_t = {kr}"
        )));
    }
    if count != libc::HOST_CPU_LOAD_INFO_COUNT {
        return Err(PlatformError::Other(format!(
            "host_statistics(HOST_CPU_LOAD_INFO) 返回长度异常：{count}"
        )));
    }
    let at = |state: libc::c_int| load.cpu_ticks[state as usize];
    Ok(CpuTicks {
        user: at(libc::CPU_STATE_USER),
        system: at(libc::CPU_STATE_SYSTEM),
        idle: at(libc::CPU_STATE_IDLE),
        nice: at(libc::CPU_STATE_NICE),
    })
}

/// 逻辑核数；取不到时返回 0（只影响展示，不影响百分比）。
#[must_use]
pub fn logical_cores() -> u32 {
    // SAFETY: sysconf 只读系统常量，不写任何内存。
    let cores = unsafe { libc::sysconf(libc::_SC_NPROCESSORS_ONLN) };
    u32::try_from(cores).unwrap_or(0)
}

/// 阻塞式采样：读一次 → 睡 `window` → 再读一次 → 求差。
///
/// CLI 的 `rinse status` 走这条路；GUI 的 1 Hz 循环用 [`CpuSampler`]。
pub fn cpu_snapshot(window: Duration) -> Result<CpuStat, PlatformError> {
    if window < MIN_WINDOW {
        return Err(PlatformError::Other(format!(
            "CPU 采样窗口太短：{} ms（最少 {} ms）",
            window.as_millis(),
            MIN_WINDOW.as_millis()
        )));
    }
    let prev = cpu_ticks()?;
    let started = Instant::now();
    std::thread::sleep(window);
    let cur = cpu_ticks()?;
    let elapsed = started.elapsed();
    CpuStat::between(prev, cur, millis(elapsed), logical_cores()).ok_or_else(|| {
        PlatformError::Other(format!(
            "CPU 采样窗口内没有任何 tick 增长（{} ms），无法给出百分比",
            elapsed.as_millis()
        ))
    })
}

/// 增量采样器：每次 [`Self::sample`] 与上一次采样求差，适合 1 Hz 轮询。
///
/// 第一次调用返回 `Ok(None)`（没有上一份 tick，不能编造百分比）。
#[derive(Debug, Clone)]
pub struct CpuSampler {
    window: Duration,
    last: Option<(CpuTicks, Instant)>,
}

impl CpuSampler {
    /// `window` 是期望的采样间隔（用于判断样本是否过期），最小 [`MIN_WINDOW`]。
    #[must_use]
    pub fn new(window: Duration) -> Self {
        Self {
            window: window.max(MIN_WINDOW),
            last: None,
        }
    }

    /// 采一次。返回 `None` 表示：首次采样、窗口太短（会被丢弃，但基准保留）、
    /// 或间隔超过 3 倍窗口（睡眠/唤醒，基准重置）——这些情况都必须丢弃而不是硬算。
    pub fn sample(&mut self) -> Result<Option<CpuStat>, PlatformError> {
        let ticks = cpu_ticks()?;
        let now = Instant::now();
        let Some((prev, prev_at)) = self.last else {
            self.last = Some((ticks, now));
            return Ok(None);
        };
        let elapsed = now.saturating_duration_since(prev_at);
        if elapsed > self.window * STALE_FACTOR {
            // 睡眠/挂起：重置基准，下一次从头开始。
            self.last = Some((ticks, now));
            return Ok(None);
        }
        if elapsed < MIN_WINDOW {
            // 窗口太短：这次不报数，但**保留旧基准**，下一次窗口会更长。
            // 若在这里替换基准，连续点两下「重新读取」就会一直得到 100 ms 窗口的噪声值。
            return Ok(None);
        }
        self.last = Some((ticks, now));
        Ok(CpuStat::between(
            prev,
            ticks,
            millis(elapsed),
            logical_cores(),
        ))
    }
}

/// 单个核在采样窗口内的占用。
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct CoreBusy {
    pub index: u32,
    pub user_percent: f64,
    pub system_percent: f64,
    pub idle_percent: f64,
    pub nice_percent: f64,
}

impl CoreBusy {
    /// 该核的占用率 = 100 − 空闲。
    #[must_use]
    pub fn busy_percent(&self) -> f64 {
        (self.user_percent + self.system_percent + self.nice_percent).clamp(0.0, 100.0)
    }
}

/// 按核采样：读两次 `host_processor_info` 求差，返回每个核的占用。
///
/// 用途有两个：
/// 1. 验证聚合值——`host_statistics(HOST_CPU_LOAD_INFO)` 给的是各核 tick 之和，
///    按核平均应与 [`cpu_snapshot`] 的结果一致（差几十毫秒的窗口错位属正常）；
/// 2. 解释「为什么 CPU 百分比只有 20%」——本机实测 `yes` 只吃满 2 个核时，
///    0/1 核各 ~100%，其余核接近 0，聚合值就是 20%，这不是算错。
pub fn per_core_usage(window: Duration) -> Result<Vec<CoreBusy>, PlatformError> {
    if window < MIN_WINDOW {
        return Err(PlatformError::Other(format!(
            "CPU 采样窗口太短：{} ms（最少 {} ms）",
            window.as_millis(),
            MIN_WINDOW.as_millis()
        )));
    }
    let (cores_before, ticks_before) = read_processor_ticks()?;
    std::thread::sleep(window);
    let (cores_after, ticks_after) = read_processor_ticks()?;
    if cores_before != cores_after {
        return Err(PlatformError::Other(format!(
            "采样期间核数发生变化：{cores_before} → {cores_after}"
        )));
    }
    let mut usage = Vec::with_capacity(cores_after as usize);
    for (index, (before, after)) in ticks_before.iter().zip(&ticks_after).enumerate() {
        let delta = |state: usize| after[state].wrapping_sub(before[state]);
        let user = u64::from(delta(0));
        let system = u64::from(delta(1));
        let idle = u64::from(delta(2));
        let nice = u64::from(delta(3));
        let total = user + system + idle + nice;
        let pct = |ticks: u64| {
            if total == 0 {
                0.0
            } else {
                ticks as f64 * 100.0 / total as f64
            }
        };
        usage.push(CoreBusy {
            #[allow(clippy::cast_possible_truncation)]
            index: index as u32,
            user_percent: pct(user),
            system_percent: pct(system),
            idle_percent: pct(idle),
            nice_percent: pct(nice),
        });
    }
    Ok(usage)
}

/// 读一次每核累计 tick；内核分配的数组在这里立刻归还。
#[allow(deprecated)] // mach_host_self / mach_task_self_ 被标记 deprecated，行为等价。
fn read_processor_ticks() -> Result<(u32, Vec<[u32; 4]>), PlatformError> {
    let mut cores: libc::natural_t = 0;
    let mut info: libc::processor_info_array_t = std::ptr::null_mut();
    let mut count: libc::mach_msg_type_number_t = 0;
    // SAFETY: host_processor_info 按内核约定写出核数与属性数组；数组由内核分配，
    // 必须在读完以后用 vm_deallocate 归还（下面就是这一步）。
    let kr = unsafe {
        libc::host_processor_info(
            libc::mach_host_self(),
            libc::PROCESSOR_CPU_LOAD_INFO,
            &mut cores,
            &mut info,
            &mut count,
        )
    };
    if kr != libc::KERN_SUCCESS {
        return Err(PlatformError::Other(format!(
            "host_processor_info(PROCESSOR_CPU_LOAD_INFO) 失败：kern_return_t = {kr}"
        )));
    }
    let mut ticks = Vec::with_capacity(cores as usize);
    if info.is_null() {
        return Ok((cores, ticks));
    }
    // SAFETY: 内核返回的是 cores 个 processor_cpu_load_info 连续排列的数组。
    let load = info.cast::<libc::processor_cpu_load_info>();
    for index in 0..cores as usize {
        let entry = unsafe { &*load.add(index) };
        ticks.push(entry.cpu_ticks);
    }
    let bytes = (count as usize).saturating_mul(std::mem::size_of::<libc::integer_t>());
    // SAFETY: info/count 来自上面的 host_processor_info，成对释放一次。
    let freed =
        unsafe { libc::vm_deallocate(libc::mach_task_self_, info as libc::vm_address_t, bytes) };
    if freed != libc::KERN_SUCCESS {
        // 释放失败不影响本次读数，只是内核内存要等进程退出才回收。
        eprintln!("rinse-macos: vm_deallocate 失败：kern_return_t = {freed}");
    }
    Ok((cores, ticks))
}

fn millis(duration: Duration) -> u64 {
    u64::try_from(duration.as_millis()).unwrap_or(u64::MAX)
}
