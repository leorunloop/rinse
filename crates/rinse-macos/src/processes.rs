//! 活跃进程资源快照采集（`libproc` + `proc_pid_rusage`，只读）。
//!
//! 足迹优先取 `ri_phys_footprint`（与活动监视器同口径）；系统进程可能 `EPERM`，
//! 此时降级为 `PROC_PIDTASKINFO.pti_resident_size` 并标记不精确。

use std::collections::HashMap;
use std::ffi::c_void;
use std::path::{Path, PathBuf};
use std::sync::OnceLock;
use std::time::{Duration, Instant};

use rinse_core::{ProcessEntry, RunningAppProcess};

use crate::cpu::logical_cores;

/// 榜单每类保留的最大进程条数。
const TOP_LIMIT: usize = 4;
/// CPU 增量计算最小采样窗口，避免极短间隔噪声放大。
const MIN_CPU_WINDOW: Duration = Duration::from_millis(500);
/// 超过目标间隔 3 倍视为休眠恢复，丢弃上一帧进程基线。
const STALE_FACTOR: u32 = 3;

#[repr(C)]
struct ProcTaskInfoRaw {
    pti_virtual_size: u64,
    pti_resident_size: u64,
    pti_total_user: u64,
    pti_total_system: u64,
    pti_threads_user: u64,
    pti_threads_system: u64,
    pti_policy: i32,
    pti_faults: i32,
    pti_pageins: i32,
    pti_cow_faults: i32,
    pti_messages_sent: i32,
    pti_messages_received: i32,
    pti_syscalls_mach: i32,
    pti_syscalls_unix: i32,
    pti_csw: i32,
    pti_threadnum: i32,
    pti_numrunning: i32,
    pti_priority: i32,
}

#[repr(C)]
struct ProcBsdInfoRaw {
    pbi_flags: u32,
    pbi_status: u32,
    pbi_xstatus: u32,
    pbi_pid: u32,
    pbi_ppid: u32,
    pbi_uid: u32,
    pbi_gid: u32,
    pbi_ruid: u32,
    pbi_rgid: u32,
    pbi_svuid: u32,
    pbi_svgid: u32,
    rfu_1: u32,
    pbi_comm: [u8; 16],
    pbi_name: [u8; 32],
    pbi_nfiles: u32,
    pbi_pgid: u32,
    pbi_pjobc: u32,
    e_tdev: u32,
    e_tpgid: u32,
    pbi_nice: i32,
    pbi_start_tvsec: u64,
    pbi_start_tvusec: u64,
}

const PROC_ALL_PIDS: u32 = 1;
const PROC_PIDTBSDINFO: libc::c_int = 3;
const PROC_PIDTASKINFO: libc::c_int = 4;
const PROC_PIDPATHINFO_MAXSIZE: u32 = 4096;

#[repr(C)]
struct MachTimebaseInfoRaw {
    numer: u32,
    denom: u32,
}

unsafe extern "C" {
    fn mach_timebase_info(info: *mut MachTimebaseInfoRaw) -> i32;
    fn proc_listpids(
        type_: u32,
        typeinfo: u32,
        buffer: *mut c_void,
        buffersize: libc::c_int,
    ) -> libc::c_int;
    fn proc_pidinfo(
        pid: libc::c_int,
        flavor: libc::c_int,
        arg: u64,
        buffer: *mut c_void,
        buffersize: libc::c_int,
    ) -> libc::c_int;
    fn proc_name(pid: libc::c_int, buffer: *mut c_void, buffersize: u32) -> libc::c_int;
    fn proc_pidpath(pid: libc::c_int, buffer: *mut c_void, buffersize: u32) -> libc::c_int;
}

/// 一次 `libproc` 采样到的原始进程读数（未归组）。
#[derive(Debug, Clone)]
pub struct RawProcess {
    /// 进程号。
    pub pid: i32,
    /// 父进程号。
    pub ppid: i32,
    /// 属主 UID。
    pub uid: u32,
    /// 进程启动时刻 `(秒, 微秒)`，用于识别 PID 复用。
    pub start_key: (u64, u64),
    /// 进程名（可执行文件名优先）。
    pub name: String,
    /// 累计 CPU tick（用户 + 系统）。
    pub total_cpu_ticks: u64,
    /// 物理内存足迹；读不到 `rusage` 时降级为 RSS。
    /// 物理内存足迹；读不到 `rusage` 时降级为 RSS。
    pub memory_bytes: u64,
    /// 足迹是否来自 `ri_phys_footprint`。
    /// 足迹是否来自 `ri_phys_footprint`。
    pub footprint_exact: bool,
    /// 累计读盘字节（用于判断是否正在高 I/O 活跃）。
    /// 累计读盘字节（用于判断是否正在高 I/O 活跃）。
    pub disk_read_bytes: u64,
    /// 累计写盘字节。
    /// 累计写盘字节。
    pub disk_written_bytes: u64,
    /// 可执行文件路径。
    pub executable_path: Option<PathBuf>,
    /// 进程启动时刻（Unix 秒），用于识别 PID 复用。
    /// 进程启动时刻（Unix 秒），用于识别 PID 复用。
    pub started_unix: u64,
}

type StartKey = (u64, u64);
type ProcessBaseline = (Instant, HashMap<i32, (StartKey, u64)>);

/// 读取本机 `mach_absolute_time` tick 到纳秒的换算分子/分母（Apple Silicon 为 `125/3`）。
pub(crate) fn mach_timebase() -> (u64, u64) {
    static TIMEBASE: OnceLock<(u64, u64)> = OnceLock::new();
    *TIMEBASE.get_or_init(|| {
        let mut info = MachTimebaseInfoRaw { numer: 1, denom: 1 };
        // SAFETY: `info` 布局与内核 `mach_timebase_info_data_t` 一致，只读写入两个 `u32`。
        if unsafe { mach_timebase_info(&raw mut info) } == 0 && info.denom > 0 {
            (u64::from(info.numer), u64::from(info.denom))
        } else {
            (1, 1)
        }
    })
}

/// 把进程累计 Mach tick 增量折算成相对整机总容量的 CPU 百分比（0–100）。
pub(crate) fn ticks_to_machine_percent(
    delta_ticks: u64,
    elapsed_ns: u128,
    cores: u32,
    timebase: (u64, u64),
) -> Option<f64> {
    let tb_denom = u128::from(timebase.1);
    if tb_denom == 0 || elapsed_ns == 0 {
        return None;
    }
    let delta_ns = u128::from(delta_ticks).saturating_mul(u128::from(timebase.0)) / tb_denom;
    let total_capacity_ns = elapsed_ns.saturating_mul(u128::from(cores.max(1)));
    if total_capacity_ns == 0 {
        return None;
    }
    Some((delta_ns as f64 * 100.0 / total_capacity_ns as f64).clamp(0.0, 100.0))
}

/// 进程榜单采样器：保存上一帧 `(pid, 启动时间戳, 累计 CPU tick)`，用于连续求差得出 CPU 占比。
#[derive(Debug, Clone)]
pub struct ProcessSampler {
    window: Duration,
    baseline: Option<ProcessBaseline>,
}

impl ProcessSampler {
    /// 构建给定预期节奏的进程采样器。
    #[must_use]
    pub fn new(window: Duration) -> Self {
        Self {
            window: window.max(MIN_CPU_WINDOW),
            baseline: None,
        }
    }

    /// 采集并返回 `(top_cpu_processes, top_memory_processes)`。
    pub fn sample(&mut self) -> (Vec<ProcessEntry>, Vec<ProcessEntry>) {
        let (top_cpu, top_memory, _) = self.sample_with_raw();
        (top_cpu, top_memory)
    }

    /// 同 [`Self::sample`]，但把本帧的全量进程读数一并交出。
    ///
    /// 给内存趋势用：10 秒一帧的分组可以直接消费这份快照，不必再枚举一遍全量进程。
    pub fn sample_with_raw(&mut self) -> (Vec<ProcessEntry>, Vec<ProcessEntry>, Vec<RawProcess>) {
        let now = Instant::now();
        let raw = collect_raw_processes();
        let mut cpu_by_pid: HashMap<i32, f64> = HashMap::new();

        let elapsed_ns = self.baseline.as_ref().and_then(|(prev_at, prev_map)| {
            let elapsed = now.saturating_duration_since(*prev_at);
            if elapsed < MIN_CPU_WINDOW || elapsed > self.window * STALE_FACTOR {
                return None;
            }
            let ns = elapsed.as_nanos();
            let cores = logical_cores().max(1);
            let tb = mach_timebase();
            for item in &raw {
                if let Some((start_key, prev_ticks)) = prev_map.get(&item.pid)
                    && *start_key == item.start_key
                    && item.total_cpu_ticks >= *prev_ticks
                    && let Some(pct) =
                        ticks_to_machine_percent(item.total_cpu_ticks - *prev_ticks, ns, cores, tb)
                {
                    cpu_by_pid.insert(item.pid, pct);
                }
            }
            Some(())
        });

        let should_reset_baseline = match &self.baseline {
            None => true,
            Some((prev_at, _)) => {
                let elapsed = now.saturating_duration_since(*prev_at);
                elapsed >= MIN_CPU_WINDOW || elapsed > self.window * STALE_FACTOR
            }
        };
        if should_reset_baseline {
            let next_map = raw
                .iter()
                .map(|p| (p.pid, (p.start_key, p.total_cpu_ticks)))
                .collect();
            self.baseline = Some((now, next_map));
        }

        let mut mem_entries: Vec<ProcessEntry> = raw
            .iter()
            .filter(|p| p.memory_bytes > 0)
            .map(|p| ProcessEntry {
                pid: p.pid,
                name: p.name.clone(),
                cpu_percent: elapsed_ns.and_then(|()| cpu_by_pid.get(&p.pid).copied()),
                memory_bytes: p.memory_bytes,
            })
            .collect();
        mem_entries.sort_by(|a, b| {
            b.memory_bytes
                .cmp(&a.memory_bytes)
                .then_with(|| a.name.cmp(&b.name))
        });
        mem_entries.truncate(TOP_LIMIT);

        let top_cpu = if elapsed_ns.is_some() {
            let mut cpu_entries: Vec<ProcessEntry> = raw
                .iter()
                .filter_map(|p| {
                    let pct = cpu_by_pid.get(&p.pid).copied()?;
                    Some(ProcessEntry {
                        pid: p.pid,
                        name: p.name.clone(),
                        cpu_percent: Some(pct),
                        memory_bytes: p.memory_bytes,
                    })
                })
                .collect();
            cpu_entries.sort_by(|a, b| {
                let lhs = a.cpu_percent.unwrap_or(0.0);
                let rhs = b.cpu_percent.unwrap_or(0.0);
                rhs.total_cmp(&lhs).then_with(|| a.name.cmp(&b.name))
            });
            cpu_entries.truncate(TOP_LIMIT);
            cpu_entries
        } else {
            Vec::new()
        };

        (top_cpu, mem_entries, raw)
    }
}

/// 瞬时只采集按内存降序的 Top 进程（无 CPU 差值窗口）。
#[must_use]
pub fn top_memory_snapshot() -> Vec<ProcessEntry> {
    let mut mem_entries: Vec<ProcessEntry> = collect_raw_processes()
        .into_iter()
        .filter(|p| p.memory_bytes > 0)
        .map(|p| ProcessEntry {
            pid: p.pid,
            name: p.name,
            cpu_percent: None,
            memory_bytes: p.memory_bytes,
        })
        .collect();
    mem_entries.sort_by(|a, b| {
        b.memory_bytes
            .cmp(&a.memory_bytes)
            .then_with(|| a.name.cmp(&b.name))
    });
    mem_entries.truncate(TOP_LIMIT);
    mem_entries
}

/// 采集全部活跃进程的原始读数；供跨模块的内存快照复用。
pub(crate) fn collect_raw_processes() -> Vec<RawProcess> {
    // SAFETY: 传空指针探测全部 PID 所需缓冲区大小。
    let bytes = unsafe { proc_listpids(PROC_ALL_PIDS, 0, std::ptr::null_mut(), 0) };
    if bytes <= 0 {
        return Vec::new();
    }
    let pid_stride = size_of::<libc::pid_t>();
    let estimated = usize::try_from(bytes).unwrap_or(0) / pid_stride + 32;
    let mut pids = vec![0_i32; estimated];
    let buf_bytes = libc::c_int::try_from(pids.len().saturating_mul(pid_stride)).unwrap_or(0);
    // SAFETY: `pids` 已分配 `buf_bytes` 字节可写空间。
    let actual_bytes =
        unsafe { proc_listpids(PROC_ALL_PIDS, 0, pids.as_mut_ptr().cast(), buf_bytes) };
    if actual_bytes <= 0 {
        return Vec::new();
    }
    let count = usize::try_from(actual_bytes).unwrap_or(0) / pid_stride;

    let mut out = Vec::with_capacity(count);
    for &pid in pids.iter().take(count) {
        if pid <= 0 {
            continue;
        }
        if let Some(entry) = read_one_process(pid) {
            out.push(entry);
        }
    }
    out
}

fn read_one_process(pid: i32) -> Option<RawProcess> {
    let mut task = std::mem::MaybeUninit::<ProcTaskInfoRaw>::zeroed();
    let task_size = libc::c_int::try_from(size_of::<ProcTaskInfoRaw>()).ok()?;
    // SAFETY: `task` 大小与 `PROC_PIDTASKINFO` 匹配。
    let task_rc = unsafe {
        proc_pidinfo(
            pid,
            PROC_PIDTASKINFO,
            0,
            task.as_mut_ptr().cast(),
            task_size,
        )
    };
    if task_rc != task_size {
        return None;
    }
    // SAFETY: 返回字节数等于 `ProcTaskInfoRaw` 大小，所有字段已完成内核写入。
    let task = unsafe { task.assume_init() };

    let mut bsd = std::mem::MaybeUninit::<ProcBsdInfoRaw>::zeroed();
    let bsd_size = libc::c_int::try_from(size_of::<ProcBsdInfoRaw>()).ok()?;
    // SAFETY: `bsd` 大小与 `PROC_PIDTBSDINFO` 匹配。
    let bsd_rc =
        unsafe { proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, bsd.as_mut_ptr().cast(), bsd_size) };
    let (start_key, comm_fallback, ppid, uid) = if bsd_rc == bsd_size {
        // SAFETY: 内核写满 `ProcBsdInfoRaw`。
        let bsd = unsafe { bsd.assume_init() };
        let comm = c_bytes_to_string(&bsd.pbi_name).or_else(|| c_bytes_to_string(&bsd.pbi_comm));
        let ppid = i32::try_from(bsd.pbi_ppid).unwrap_or(0);
        (
            (bsd.pbi_start_tvsec, bsd.pbi_start_tvusec),
            comm,
            ppid,
            bsd.pbi_uid,
        )
    } else {
        ((0, 0), None, 0, 0)
    };

    let mut path_buf = [0_u8; 4096];
    // SAFETY: `path_buf` 满足 `PROC_PIDPATHINFO_MAXSIZE`（4096 字节）长度要求。
    let got_path =
        unsafe { proc_pidpath(pid, path_buf.as_mut_ptr().cast(), PROC_PIDPATHINFO_MAXSIZE) };
    let executable_path = if got_path > 0 {
        c_bytes_to_string(&path_buf).map(PathBuf::from)
    } else {
        None
    };
    let path_name = executable_path.as_ref().and_then(|full_path| {
        full_path
            .file_name()
            .map(|s| s.to_string_lossy().into_owned())
            .filter(|s| !s.is_empty())
    });

    let mut name_buf = [0_u8; 256];
    let name_len = u32::try_from(name_buf.len()).ok()?;
    // SAFETY: `name_buf` 为 256 字节栈缓冲。
    let got_name = unsafe { proc_name(pid, name_buf.as_mut_ptr().cast(), name_len) };
    let short_name = if got_name > 0 {
        c_bytes_to_string(&name_buf)
    } else {
        None
    };
    let name = path_name.or(short_name).or(comm_fallback)?;

    // 足迹优先走 `rusage`；系统进程可能 `EPERM`，此时降级 RSS 并标注不精确。
    let residency = crate::rusage::read(pid);
    let (memory_bytes, footprint_exact, disk_read_bytes, disk_written_bytes) = match residency {
        Some(sample) => (
            sample.footprint_bytes,
            true,
            sample.disk_read_bytes,
            sample.disk_written_bytes,
        ),
        None => (task.pti_resident_size, false, 0, 0),
    };

    Some(RawProcess {
        pid,
        ppid,
        uid,
        start_key,
        name,
        total_cpu_ticks: task.pti_total_user.saturating_add(task.pti_total_system),
        memory_bytes,
        footprint_exact,
        disk_read_bytes,
        disk_written_bytes,
        executable_path,
        started_unix: start_key.0,
    })
}

/// 全部运行中的、属于某个 `.app` 包的进程（主进程、Helper、XPC 均在内）。
///
/// 卸载前需要先退出这些进程；这里只读枚举，不发送任何信号。
#[must_use]
pub fn running_app_processes() -> Vec<RunningAppProcess> {
    collect_raw_processes()
        .into_iter()
        .filter_map(|process| {
            let executable_path = process.executable_path?;
            // 独立守护进程（如 `/Library/PrivilegedHelperTools/<id>`）不在 `.app` 内，
            // 不能因为找不到 `.app` 祖先就丢弃；`bundle_id` 留空，交给卸载扫描按路径/文件名匹配。
            let bundle_id = app_bundle_ancestor(&executable_path)
                .and_then(|app| crate::bundles::bundle_info(&app).ok())
                .map(|info| info.id);
            Some(RunningAppProcess {
                pid: u32::try_from(process.pid).ok()?,
                name: process.name,
                bundle_id,
                executable_path,
            })
        })
        .collect()
}

/// 可执行文件所在的最内层 `.app` 包。
fn app_bundle_ancestor(path: &Path) -> Option<PathBuf> {
    path.ancestors()
        .find(|candidate| candidate.extension().is_some_and(|ext| ext == "app"))
        .map(Path::to_path_buf)
}

fn c_bytes_to_string(buf: &[u8]) -> Option<String> {
    let end = buf.iter().position(|b| *b == 0).unwrap_or(buf.len());
    if end == 0 {
        return None;
    }
    let text = String::from_utf8_lossy(&buf[..end]).trim().to_owned();
    if text.is_empty() { None } else { Some(text) }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn apple_silicon_timebase_scales_ticks_to_expected_machine_percent() {
        // 1 秒内吃满 1 核（24_000_000 ticks @ 125/3 ns/tick = 1s），10 核机上应占整机 10.0%。
        let pct = ticks_to_machine_percent(24_000_000, 1_000_000_000, 10, (125, 3))
            .expect("有效时间基与窗口必须算出占比");
        assert!((pct - 10.0).abs() < 1e-6, "实际：{pct}");

        // x86_64 1:1 纳秒时间基上，1e9 ticks 在 10 核机同样为 10.0%。
        let intel = ticks_to_machine_percent(1_000_000_000, 1_000_000_000, 10, (1, 1))
            .expect("1:1 时间基必须算出占比");
        assert!((intel - 10.0).abs() < 1e-6, "实际：{intel}");
    }
}
