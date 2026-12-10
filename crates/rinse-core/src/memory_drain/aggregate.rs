//! 进程归组、系统进程隔离与可重置子进程判定。

use std::collections::BTreeMap;
use std::path::Path;

use super::model::{MemoryProcessGroup, ProcessChildEntry, ProcessGroupKind, RawProcessSample};

/// 子进程被判为「可重置」的最小足迹（256 MiB）。
const RESETTABLE_CHILD_MIN_BYTES: u64 = 256 * 1024 * 1024;

/// 判断一个进程是否必须保护，返回原因。
///
/// 判定顺序（先命中先返回）：Rinse 自身 → 内核/系统关键进程名 → root 属主且位于系统目录。
///
/// 参数多是因为判定要同时看身份（PID / Bundle ID）、名字、UID 与可执行路径；
/// 拆成结构体只会把同样的字段搬一层，不增加可读性。
#[must_use]
#[expect(
    clippy::too_many_arguments,
    reason = "保护判定天然要跨身份、名字、UID 与路径四个维度；包成结构体只是搬运"
)]
pub fn system_protected_reason(
    uid: u32,
    name: &str,
    executable_path: Option<&Path>,
    pid: i32,
    self_pid: i32,
    bundle_id: Option<&str>,
    self_bundle_id: Option<&str>,
) -> Option<&'static str> {
    if pid == self_pid {
        return Some("Rinse 自身进程：释放内存时不参与，避免自己打断自己");
    }
    if let (Some(own), Some(id)) = (self_bundle_id, bundle_id)
        && own == id
    {
        return Some("Rinse 自身所在的应用包：整体受保护");
    }
    if let Some(reason) = critical_process_reason(name) {
        return Some(reason);
    }
    if uid == 0
        && let Some(path) = executable_path
        && is_system_directory(path)
    {
        return Some("系统 root 进程，位于系统目录，不可退出");
    }
    None
}

/// 系统关键进程名 → 人话原因。
fn critical_process_reason(name: &str) -> Option<&'static str> {
    let lowered = name.to_ascii_lowercase();
    let reason = match lowered.as_str() {
        "kernel_task" => "内核任务：负责调度与内存压缩，退出等同于关机",
        "launchd" => "系统启动器：所有用户态进程的父进程，不可退出",
        "windowserver" => "系统图形合成器：随外接屏分辨率与窗口数量增长，退出会导致登录会话中断",
        "mds" | "mds_stores" => "Spotlight 索引服务：退出会中断全盘搜索与索引",
        "loginwindow" => "登录窗口进程：退出会注销当前用户会话",
        "finder" => "访达：系统外壳的一部分，退出会失去桌面与文件浏览",
        "dock" => "程序坞：退出会失去 Dock 与 Mission Control",
        "systemuiserver" => "系统 UI 服务：菜单栏与状态项由它绘制",
        "coreaudiod" => "核心音频服务：退出会导致全部音频中断",
        "bluetoothd" => "蓝牙服务：退出会断开蓝牙外设",
        "cfprefsd" => "偏好设置守护进程：退出会让所有应用的设置读写失效",
        "distnoted" => "分布式通知守护进程：退出会中断应用间通知",
        "notifyd" => "通知守护进程：退出会中断系统与通知中心的联动",
        "syslogd" => "系统日志守护进程：退出会丢失日志采集",
        "mdworker" => "Spotlight 索引器：退出会中断当前索引任务",
        _ if lowered.starts_with("mdworker") => "Spotlight 索引器：退出会中断当前索引任务",
        _ => return None,
    };
    Some(reason)
}

/// 可执行路径是否位于系统目录。
fn is_system_directory(path: &Path) -> bool {
    const SYSTEM_PREFIXES: [&str; 4] = ["/System/", "/usr/", "/sbin/", "/Library/Apple/"];
    let text = path.to_string_lossy();
    SYSTEM_PREFIXES
        .iter()
        .any(|prefix| text.starts_with(prefix))
}

/// 把平台层采到的原始进程样本聚合成分组。
///
/// 归组优先级：`.app` 包（按 Bundle ID，缺失时按包路径）→ 系统保护进程（按名字）→
/// 其余用户进程（按名字）。结果按足迹降序、同值按名字升序，保证确定性。
#[must_use]
pub fn aggregate_process_groups(
    samples: &[RawProcessSample],
    self_pid: i32,
    self_bundle_id: Option<&str>,
) -> Vec<MemoryProcessGroup> {
    let mut buckets: BTreeMap<String, Bucket> = BTreeMap::new();
    for sample in samples {
        if sample.pid <= 0 {
            continue;
        }
        let reason = system_protected_reason(
            sample.uid,
            &sample.name,
            sample.executable_path.as_deref().map(Path::new),
            sample.pid,
            self_pid,
            sample.bundle_id.as_deref(),
            self_bundle_id,
        );
        let key = group_key(sample, reason.is_some());
        let bucket = buckets.entry(key).or_insert_with(|| Bucket::new(sample));
        bucket.push(sample, reason);
    }

    let mut groups: Vec<MemoryProcessGroup> = buckets.into_values().map(Bucket::finish).collect();
    groups.sort_by(|a, b| {
        b.footprint_bytes
            .cmp(&a.footprint_bytes)
            .then_with(|| a.name.cmp(&b.name))
            .then_with(|| a.id.cmp(&b.id))
    });
    groups
}

/// 分组的归并键。
fn group_key(sample: &RawProcessSample, protected: bool) -> String {
    if protected {
        return format!("sys:{}", sample.name);
    }
    if let Some(bundle_id) = sample.bundle_id.as_deref().filter(|id| !id.is_empty()) {
        return format!("app:{bundle_id}");
    }
    if let Some(path) = sample
        .bundle_path
        .as_deref()
        .filter(|path| !path.is_empty())
    {
        return format!("app:{path}");
    }
    format!("proc:{}", sample.name)
}

/// 归并过程中的可变桶。
struct Bucket {
    id: String,
    kind: ProcessGroupKind,
    name: String,
    bundle_id: Option<String>,
    bundle_path: Option<String>,
    protected_reason: Option<String>,
    samples: Vec<RawProcessSample>,
}

impl Bucket {
    fn new(sample: &RawProcessSample) -> Self {
        Self {
            id: String::new(),
            kind: ProcessGroupKind::StandaloneProcess,
            name: sample.name.clone(),
            bundle_id: sample.bundle_id.clone(),
            bundle_path: sample.bundle_path.clone(),
            protected_reason: None,
            samples: Vec::new(),
        }
    }

    fn push(&mut self, sample: &RawProcessSample, reason: Option<&'static str>) {
        if self.protected_reason.is_none() {
            self.protected_reason = reason.map(str::to_owned);
        }
        if self.samples.is_empty() {
            let (id, kind, name) = describe(sample, reason.is_some());
            self.id = id;
            self.kind = kind;
            self.name = name;
        }
        self.samples.push(sample.clone());
    }

    /// 选主进程。
    ///
    /// `.app` 分组必须选「真实应用主进程」：Helper / Renderer 的足迹常常比主程序大，
    /// 若按足迹取最大，主程序会被挤进 `children`，甚至被误当成可重置子进程。优先级：
    /// 主可执行文件路径 → 根进程 → 名字无子进程标记 → PID 升序。
    /// 非 `.app` 分组按根进程 → 足迹降序 → PID 升序。
    fn primary_pid(&self, ordered: &[RawProcessSample], pids: &[i32]) -> i32 {
        let Some(first) = ordered.first() else {
            return 0;
        };
        let mut winner = first;
        for candidate in ordered.iter().skip(1) {
            if self.is_better_primary(candidate, winner, pids) {
                winner = candidate;
            }
        }
        winner.pid
    }

    fn is_better_primary(
        &self,
        candidate: &RawProcessSample,
        current: &RawProcessSample,
        pids: &[i32],
    ) -> bool {
        let key = |sample: &RawProcessSample| -> (u8, u8, u8, std::cmp::Reverse<u64>, i32) {
            let main_rank = if self.kind == ProcessGroupKind::AppBundle
                && is_main_executable(sample, self.bundle_path.as_deref())
            {
                0
            } else {
                1
            };
            let root_rank = if pids.contains(&sample.ppid) { 1 } else { 0 };
            let helper_rank = if has_child_marker(&sample.name) { 1 } else { 0 };
            (
                main_rank,
                root_rank,
                helper_rank,
                std::cmp::Reverse(sample.footprint_bytes),
                sample.pid,
            )
        };
        key(candidate) < key(current)
    }

    fn finish(mut self) -> MemoryProcessGroup {
        let mut ordered = std::mem::take(&mut self.samples);
        ordered.sort_by(|a, b| {
            b.footprint_bytes
                .cmp(&a.footprint_bytes)
                .then_with(|| a.pid.cmp(&b.pid))
        });
        let mut pids: Vec<i32> = ordered.iter().map(|sample| sample.pid).collect();
        pids.sort_unstable();
        let primary_pid = self.primary_pid(&ordered, &pids);
        let footprint_bytes = ordered.iter().fold(0_u64, |sum, sample| {
            sum.saturating_add(sample.footprint_bytes)
        });
        let footprint_exact = ordered.iter().all(|sample| sample.footprint_exact);
        let cpu_total = ordered
            .iter()
            .filter_map(|sample| sample.cpu_percent)
            .sum::<f64>()
            .clamp(0.0, 100.0);
        // `sum::<f64>()` 在没有任何 CPU 读数时可能是 -0.0；JSON 里写成 0.0 更干净。
        let cpu_percent = if cpu_total == 0.0 { 0.0 } else { cpu_total };
        let disk_io_active = ordered.iter().any(|sample| sample.disk_io_active);
        let mut children: Vec<ProcessChildEntry> = ordered
            .iter()
            .filter(|sample| sample.pid != primary_pid)
            .map(|sample| ProcessChildEntry {
                pid: sample.pid,
                name: sample.name.clone(),
                footprint_bytes: sample.footprint_bytes,
                resettable_subprocess: is_resettable_child(sample),
            })
            .collect();
        children.sort_by(|a, b| {
            b.footprint_bytes
                .cmp(&a.footprint_bytes)
                .then_with(|| a.pid.cmp(&b.pid))
        });
        MemoryProcessGroup {
            id: self.id,
            kind: self.kind,
            name: self.name,
            bundle_id: self.bundle_id.filter(|id| !id.is_empty()),
            bundle_path: self.bundle_path,
            primary_pid,
            process_count: u32::try_from(ordered.len()).unwrap_or(u32::MAX),
            pids,
            footprint_bytes,
            footprint_exact,
            cpu_percent,
            disk_io_active,
            protected: self.protected_reason.is_some(),
            protected_reason: self.protected_reason,
            growth: None,
            children,
        }
    }
}

/// 可执行文件是否就是 `.app` 的主程序：直接在 `Contents/MacOS/` 下，且不在子组件目录里。
fn is_main_executable(sample: &RawProcessSample, bundle_path: Option<&str>) -> bool {
    let Some(bundle_path) = bundle_path else {
        return false;
    };
    let Some(path) = sample.executable_path.as_deref() else {
        return false;
    };
    let prefix = format!("{}/Contents/MacOS/", bundle_path.trim_end_matches('/'));
    let Some(rest) = path.strip_prefix(&prefix) else {
        return false;
    };
    if rest.contains('/') {
        return false;
    }
    const COMPONENT_DIRS: [&str; 5] = [
        "/Frameworks/",
        "/Helpers/",
        "/XPCServices/",
        "/PlugIns/",
        "/Library/",
    ];
    !COMPONENT_DIRS.iter().any(|dir| path.contains(dir))
}

/// 名字里带这些词的多半是 Helper / Renderer，而不是应用主程序。
fn has_child_marker(name: &str) -> bool {
    let lowered = name.to_ascii_lowercase();
    ["helper", "renderer", "gpu", "plugin", "xpc"]
        .iter()
        .any(|marker| lowered.contains(marker))
}

/// 首个样本决定这个桶的 ID、形态与展示名。
fn describe(sample: &RawProcessSample, protected: bool) -> (String, ProcessGroupKind, String) {
    if protected {
        return (
            format!("sys:{}", sample.name),
            ProcessGroupKind::SystemProtected,
            sample.name.clone(),
        );
    }
    if let Some(bundle_id) = sample.bundle_id.as_deref().filter(|id| !id.is_empty()) {
        let name = sample
            .bundle_name
            .clone()
            .filter(|name| !name.is_empty())
            .unwrap_or_else(|| sample.name.clone());
        return (
            format!("app:{bundle_id}"),
            ProcessGroupKind::AppBundle,
            name,
        );
    }
    if let Some(path) = sample
        .bundle_path
        .as_deref()
        .filter(|path| !path.is_empty())
    {
        let name = Path::new(path)
            .file_stem()
            .map(|stem| stem.to_string_lossy().into_owned())
            .unwrap_or_else(|| sample.name.clone());
        return (format!("app:{path}"), ProcessGroupKind::AppBundle, name);
    }
    (
        format!("proc:{}", sample.name),
        ProcessGroupKind::StandaloneProcess,
        sample.name.clone(),
    )
}

/// 大户无 UI 子进程：名字像 Helper / Renderer / Plugin / LSP，且足迹够大。
fn is_resettable_child(sample: &RawProcessSample) -> bool {
    if sample.footprint_bytes < RESETTABLE_CHILD_MIN_BYTES {
        return false;
    }
    let lowered = sample.name.to_ascii_lowercase();
    const MARKERS: [&str; 8] = [
        "helper",
        "renderer",
        "plugin",
        "service",
        "xpc",
        "gpu",
        "gopls",
        "language server",
    ];
    MARKERS.iter().any(|marker| lowered.contains(marker))
}
