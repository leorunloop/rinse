//! 状态与内存报告的数据结构，以及**所有口径换算的纯函数**。
//!
//! 数据由 `rinse-macos` 采集（页计数、tick 计数、`statfs` 字段），结构定义与百分比换算
//! 全部在这里完成，因此 CLI、FFI、SwiftUI 共用同一份契约，并且可以在任何平台上单测。
//!
//! 口径见 [`docs/phase1-system-scan-analysis.md`](../../../docs/phase1-system-scan-analysis.md)：
//!
//! - **CPU**：`host_statistics(HOST_CPU_LOAD_INFO)` 的累计 tick 差分；
//! - **内存**：活动监视器口径 `已用 = App + 联动 + 被压缩`，压力取内核等级；
//! - **磁盘**：可用 = 含可清除空间的 important-usage 口径，同时保留真实可写空间。

use std::path::PathBuf;

use serde::{Deserialize, Serialize};

use crate::model::{FdaState, PressureLevel, SCHEMA_VERSION, unix_now};

/// 磁盘容量。
///
/// 两个「可用」字段并存是刻意的，因为它们回答的是不同问题：
///
/// - `available_bytes`（`statfs` 的 `f_bavail`）：**现在真能写进去**多少；
/// - `important_available_bytes`（CoreFoundation 的
///   `volumeAvailableCapacityForImportantUsage`）：把可清除空间也算进来，
///   与 Finder、参考对象的显示一致。
///
/// 两者之差就是 [`DiskStat::purgeable_bytes`]（可清除空间，不删文件也可能回收）。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct DiskStat {
    pub total_bytes: u64,
    /// `statfs` 的 `f_bavail`：普通用户现在就写得进去的字节数。
    pub available_bytes: u64,
    /// 含可清除空间在内的可用字节数；读不到时由平台层填成 `available_bytes`。
    pub important_available_bytes: u64,
    pub volume: String,
}

impl DiskStat {
    /// 构造并把两个可用量夹到 `[0, total]`，同时保证 `important >= available`。
    #[must_use]
    pub fn new(
        total_bytes: u64,
        available_bytes: u64,
        important_available_bytes: u64,
        volume: String,
    ) -> Self {
        let available = available_bytes.min(total_bytes);
        let important = important_available_bytes.max(available).min(total_bytes);
        Self {
            total_bytes,
            available_bytes: available,
            important_available_bytes: important,
            volume,
        }
    }

    /// 可清除空间：可清除但尚未清除的字节数（0 表示系统没给更多空间）。
    #[must_use]
    pub fn purgeable_bytes(&self) -> u64 {
        self.important_available_bytes
            .saturating_sub(self.available_bytes)
    }

    /// 已用字节 = 总量 − 含可清除的可用量。
    ///
    /// 用 `important` 而不是 `available`，是为了让卡片里的「可用 / 已用 / 百分比」
    /// 三个数字自洽（见分析稿 §D3）。
    #[must_use]
    pub fn used_bytes(&self) -> u64 {
        self.total_bytes
            .saturating_sub(self.important_available_bytes)
    }

    /// 已用百分比（0–100）。
    #[must_use]
    pub fn used_percent(&self) -> f64 {
        percent(self.used_bytes(), self.total_bytes)
    }

    /// 可用百分比（0–100），口径同 [`Self::important_available_bytes`]。
    ///
    /// 这是 `rinse-ai` 选档用的口径：用户感知的「还剩多少空间」与 Finder 一致。
    #[must_use]
    pub fn available_percent(&self) -> f64 {
        percent(self.important_available_bytes, self.total_bytes)
    }
}

/// CPU 的累计 tick（内核开机以来，`u32`，会回绕）。
///
/// 这是**原始计数**，不做任何换算；换算在 [`CpuStat::between`] 里。
/// 四个字段与 `host_cpu_load_info` 的 `cpu_ticks` 顺序一致。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct CpuTicks {
    pub user: u32,
    pub system: u32,
    pub idle: u32,
    pub nice: u32,
}

impl CpuTicks {
    /// 四态之和（`u64`，避免 `u32` 溢出）。
    #[must_use]
    pub fn total(self) -> u64 {
        u64::from(self.user)
            .saturating_add(u64::from(self.system))
            .saturating_add(u64::from(self.idle))
            .saturating_add(u64::from(self.nice))
    }
}

/// 一次 CPU 采样结果（百分比 + 采样窗口）。
///
/// macOS 的 tick 是 100 Hz/核，所以窗口越短量化误差越大：1 秒窗口（10 核 ≈ 1000 ticks）
/// 精度约 0.1%，而 250 ms 只有 250 ticks、精度 0.4%。平台层拒绝 < 500 ms 的窗口。
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct CpuStat {
    /// 用户态（不含 nice）。
    pub user_percent: f64,
    /// 内核态。
    pub system_percent: f64,
    /// 空闲。
    pub idle_percent: f64,
    /// 低优先级（nice）用户态。桌面场景通常为 0，展示时可并入用户态。
    pub nice_percent: f64,
    /// 实际采样窗口（毫秒），由两次采样之间的墙钟差得到。
    pub window_ms: u64,
    /// 逻辑核数，便于判断 tick 分辨率。
    pub cores: u32,
}

impl CpuStat {
    /// 由两次累计 tick 求差，得到一次 CPU 使用率。
    ///
    /// 返回 `None` 表示这两次采样之间**没有任何 tick 增长**（窗口太短、或刚唤醒），
    /// 此时不能编造百分比——调用方应显示「—」并重新采样。
    ///
    /// tick 是 `u32`：10 核满载约 1000 ticks/s，即约 **49.7 天回绕**一次，
    /// 因此这里一律用 `wrapping_sub`。
    #[must_use]
    pub fn between(prev: CpuTicks, cur: CpuTicks, window_ms: u64, cores: u32) -> Option<Self> {
        let user = u64::from(cur.user.wrapping_sub(prev.user));
        let system = u64::from(cur.system.wrapping_sub(prev.system));
        let idle = u64::from(cur.idle.wrapping_sub(prev.idle));
        let nice = u64::from(cur.nice.wrapping_sub(prev.nice));
        let total = user + system + idle + nice;
        if total == 0 {
            return None;
        }
        let pct = |ticks: u64| ticks as f64 * 100.0 / total as f64;
        Some(Self {
            user_percent: pct(user),
            system_percent: pct(system),
            idle_percent: pct(idle),
            nice_percent: pct(nice),
            window_ms,
            cores,
        })
    }

    /// 使用率 = 100 − 空闲（0–100）。
    #[must_use]
    pub fn usage_percent(&self) -> f64 {
        (self.user_percent + self.system_percent + self.nice_percent).clamp(0.0, 100.0)
    }

    /// 四态百分比之和，正常情况下等于 100.0（用于测试与自检）。
    #[must_use]
    pub fn sum_percent(&self) -> f64 {
        self.user_percent + self.system_percent + self.idle_percent + self.nice_percent
    }
}

/// 内存与 swap 状态。
///
/// 已用口径 = App + 联动（wired）+ 被压缩，与活动监视器的「已用内存」一致（分析稿 §2.2）。
/// `file_cache_bytes`（file-backed 页）**不计入已用**：它可被内核随时回收，
/// 也是「已用 80% 但机器不卡」的解释项。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct MemoryStat {
    pub total_bytes: u64,
    /// App 内存 = 匿名页 − 可清除页。
    pub app_bytes: u64,
    /// 联动内存（wired）：内核驻留、不可换出。
    pub wired_bytes: u64,
    /// 被压缩内存：压缩器占用的物理页。
    pub compressed_bytes: u64,
    /// 文件缓存（file-backed）：可回收，不计入已用。
    pub file_cache_bytes: u64,
    /// swap 总量。注意 macOS 的 swap 是**动态增长**的，可以是 0。
    pub swap_total_bytes: u64,
    pub swap_used_bytes: u64,
    /// 内存压力等级（来自内核，不在这里推导）。
    pub pressure: PressureLevel,
}

impl MemoryStat {
    /// 由字节数构造；`pressure` 用 [`Self::with_pressure`] 补上。
    ///
    /// 不做任何夹取——采集层给的是原始字节数，换算时再夹
    /// （这样异常值不会被悄悄吞掉，测试也看得见）。
    #[must_use]
    pub fn new(
        total_bytes: u64,
        app_bytes: u64,
        wired_bytes: u64,
        compressed_bytes: u64,
        file_cache_bytes: u64,
        swap_total_bytes: u64,
        swap_used_bytes: u64,
    ) -> Self {
        Self {
            total_bytes,
            app_bytes,
            wired_bytes,
            compressed_bytes,
            file_cache_bytes,
            swap_total_bytes,
            swap_used_bytes,
            pressure: PressureLevel::Unknown,
        }
    }

    /// 附上内核给出的压力等级。
    #[must_use]
    pub fn with_pressure(mut self, pressure: PressureLevel) -> Self {
        self.pressure = pressure;
        self
    }

    /// 已用 = App + 联动 + 被压缩（活动监视器口径）。
    #[must_use]
    pub fn used_bytes(&self) -> u64 {
        self.app_bytes
            .saturating_add(self.wired_bytes)
            .saturating_add(self.compressed_bytes)
    }

    /// 可用 = 总量 − 已用（下限 0）。
    #[must_use]
    pub fn available_bytes(&self) -> u64 {
        self.total_bytes.saturating_sub(self.used_bytes())
    }

    /// 已用百分比（0–100，超过 100 会夹到 100）。
    #[must_use]
    pub fn used_percent(&self) -> f64 {
        percent(self.used_bytes(), self.total_bytes)
    }

    /// 可用百分比（0–100）。
    #[must_use]
    pub fn available_percent(&self) -> f64 {
        percent(self.available_bytes(), self.total_bytes)
    }

    /// swap 使用百分比（0–100）。
    ///
    /// swap 总量是动态的，因此这个百分比**不适合作为压力信号**（分析稿 §D2）：
    /// 它只用于展示「已分配里用了多少」，压力判断请用 [`Self::pressure`]。
    #[must_use]
    pub fn swap_used_percent(&self) -> f64 {
        percent(self.swap_used_bytes, self.swap_total_bytes)
    }
}

/// `rinse status` 的载荷。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct StatusReport {
    pub schema_version: u32,
    pub generated_at_unix: u64,
    pub home: PathBuf,
    /// CPU 使用率；`null` 表示这次没有采样（例如 `--no-cpu`），**不是 0%**。
    pub cpu: Option<CpuStat>,
    pub disk: DiskStat,
    pub memory: MemoryStat,
    pub full_disk_access: FdaState,
}

impl StatusReport {
    #[must_use]
    pub fn new(
        home: PathBuf,
        cpu: Option<CpuStat>,
        disk: DiskStat,
        memory: MemoryStat,
        full_disk_access: FdaState,
    ) -> Self {
        Self {
            schema_version: SCHEMA_VERSION,
            generated_at_unix: unix_now(),
            home,
            cpu,
            disk,
            memory,
            full_disk_access,
        }
    }
}

/// `rinse drain` 的载荷。
///
/// 必须诚实：macOS 没有公开的系统级内存释放 API，清理工具无法真“释放”系统内存。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct MemoryReport {
    pub schema_version: u32,
    pub generated_at_unix: u64,
    pub memory: MemoryStat,
    pub notes: Vec<String>,
}

impl MemoryReport {
    #[must_use]
    pub fn new(memory: MemoryStat) -> Self {
        Self {
            schema_version: SCHEMA_VERSION,
            generated_at_unix: unix_now(),
            memory,
            notes: default_notes(),
        }
    }
}

fn default_notes() -> Vec<String> {
    vec![
        "macOS 没有公开的系统级内存释放 API；第三方清理工具无法真正“释放”系统内存。".to_owned(),
        "本报告只读取内存构成与 swap 使用情况，不执行任何释放动作。".to_owned(),
        "内存压力偏高时，真正有效的是退出占用内存的应用或重启；M2 会提供退出建议，仍需逐项确认。"
            .to_owned(),
    ]
}

/// 百分比换算：分母为 0 时返回 0.0（而不是 NaN），并夹到 0–100。
fn percent(part: u64, whole: u64) -> f64 {
    if whole == 0 {
        return 0.0;
    }
    (part as f64 * 100.0 / whole as f64).clamp(0.0, 100.0)
}

/// 卸载残留的一条候选（只读发现，不代表已删除）。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct UninstallCandidate {
    pub path: PathBuf,
    /// 残留类别，例如 `launch_agent`、`application_support`、`preferences`。
    pub category: String,
    pub bytes: u64,
}

/// `rinse spin` 的载荷：应用本体信息 + 残留候选清单。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct UninstallReport {
    pub schema_version: u32,
    pub generated_at_unix: u64,
    pub bundle_id: String,
    pub bundle_name: Option<String>,
    pub bundle_version: Option<String>,
    pub bundle_path: Option<PathBuf>,
    pub candidates: Vec<UninstallCandidate>,
    pub total_bytes: u64,
    pub notes: Vec<String>,
}

impl UninstallReport {
    #[must_use]
    pub fn new(bundle_id: impl Into<String>, candidates: Vec<UninstallCandidate>) -> Self {
        let total_bytes = candidates
            .iter()
            .fold(0_u64, |acc, item| acc.saturating_add(item.bytes));
        Self {
            schema_version: SCHEMA_VERSION,
            generated_at_unix: unix_now(),
            bundle_id: bundle_id.into(),
            bundle_name: None,
            bundle_version: None,
            bundle_path: None,
            candidates,
            total_bytes,
            notes: vec![
                "本清单只做发现，不删除任何文件；M2 才会把选中项移入废纸篓。".to_owned(),
                "残留按 bundle id 精确匹配，不会动其他应用的数据。".to_owned(),
            ],
        }
    }
}
