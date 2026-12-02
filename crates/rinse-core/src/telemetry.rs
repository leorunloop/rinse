//! 系统全景遥测结构与纯函数计算：主机摘要、网络吞吐、磁盘 I/O、电源与热门进程。
//!
//! 这些类型与换算全部保持无平台依赖与零 `unsafe`，在 `rinse-core` 内即可单测。

use serde::{Deserialize, Serialize};

/// 主机硬件摘要、开机运行时长与系统平均负载。
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct SystemInfo {
    /// 硬件机型标识（如 `Mac17,2`）。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub model: Option<String>,
    /// 处理器 / 芯片名称（如 `Apple M5`）。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub chip: Option<String>,
    /// macOS 产品版本（如 `27.2.1`）。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub os_version: Option<String>,
    /// 自上次启动以来的运行时长（秒）。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub uptime_seconds: Option<u64>,
    /// 1 分钟系统平均负载。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub load_one: Option<f64>,
    /// 5 分钟系统平均负载。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub load_five: Option<f64>,
    /// 15 分钟系统平均负载。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub load_fifteen: Option<f64>,
}

/// 某时刻非回环物理网络接口累计收发字节原始计数。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct NetworkTotals {
    /// 累计接收字节。
    pub rx_bytes: u64,
    /// 累计发送字节。
    pub tx_bytes: u64,
}

/// 网络吞吐与累计流量。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize, Deserialize)]
pub struct NetworkStat {
    /// 实时下载速率（字节/秒）；未建立采样窗口时为 `None`。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub rx_bytes_per_sec: Option<u64>,
    /// 实时上传速率（字节/秒）；未建立采样窗口时为 `None`。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub tx_bytes_per_sec: Option<u64>,
    /// 开机以来累计接收字节。
    pub total_rx_bytes: u64,
    /// 开机以来累计发送字节。
    pub total_tx_bytes: u64,
}

impl NetworkStat {
    /// 根据前后两次累计字节计数与时间窗口计算实时吞吐率。
    ///
    /// 若网卡计数回退（接口重置/移除）或窗口为 0，速率保持 `None`（绝不编造 0 B/s）。
    #[must_use]
    pub fn between(prev: Option<NetworkTotals>, cur: NetworkTotals, elapsed_ms: u64) -> Self {
        let Some(prev) = prev else {
            return Self {
                rx_bytes_per_sec: None,
                tx_bytes_per_sec: None,
                total_rx_bytes: cur.rx_bytes,
                total_tx_bytes: cur.tx_bytes,
            };
        };
        let rx_rate = cur
            .rx_bytes
            .checked_sub(prev.rx_bytes)
            .and_then(|delta| bytes_per_second(delta, elapsed_ms));
        let tx_rate = cur
            .tx_bytes
            .checked_sub(prev.tx_bytes)
            .and_then(|delta| bytes_per_second(delta, elapsed_ms));
        Self {
            rx_bytes_per_sec: rx_rate,
            tx_bytes_per_sec: tx_rate,
            total_rx_bytes: cur.rx_bytes,
            total_tx_bytes: cur.tx_bytes,
        }
    }
}

/// 某时刻块存储驱动累计读写字节原始计数。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct DiskIoTotals {
    /// 累计读取字节。
    pub read_bytes: u64,
    /// 累计写入字节。
    pub write_bytes: u64,
}

/// 磁盘底层读写吞吐与累计流量。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize, Deserialize)]
pub struct DiskIoStat {
    /// 实时磁盘读取速率（字节/秒）；未建立采样窗口时为 `None`。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub read_bytes_per_sec: Option<u64>,
    /// 实时磁盘写入速率（字节/秒）；未建立采样窗口时为 `None`。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub write_bytes_per_sec: Option<u64>,
    /// 开机以来累计读取字节。
    pub total_read_bytes: u64,
    /// 开机以来累计写入字节。
    pub total_write_bytes: u64,
}

impl DiskIoStat {
    /// 根据前后两次累计字节计数与时间窗口计算磁盘读写速率。
    #[must_use]
    pub fn between(prev: Option<DiskIoTotals>, cur: DiskIoTotals, elapsed_ms: u64) -> Self {
        let Some(prev) = prev else {
            return Self {
                read_bytes_per_sec: None,
                write_bytes_per_sec: None,
                total_read_bytes: cur.read_bytes,
                total_write_bytes: cur.write_bytes,
            };
        };
        let read_rate = cur
            .read_bytes
            .checked_sub(prev.read_bytes)
            .and_then(|delta| bytes_per_second(delta, elapsed_ms));
        let write_rate = cur
            .write_bytes
            .checked_sub(prev.write_bytes)
            .and_then(|delta| bytes_per_second(delta, elapsed_ms));
        Self {
            read_bytes_per_sec: read_rate,
            write_bytes_per_sec: write_rate,
            total_read_bytes: cur.read_bytes,
            total_write_bytes: cur.write_bytes,
        }
    }
}

/// 电源与内置电池摘要。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize, Deserialize)]
pub struct PowerStat {
    /// 是否接入外部交流电源。
    pub on_ac: bool,
    /// 电池剩余电量百分比（0–100）；桌面机型无电池时为 `None`。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub battery_percent: Option<u8>,
    /// 是否正在充电；无电池时为 `None`。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub is_charging: Option<bool>,
    /// 电池循环次数。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub cycle_count: Option<u32>,
    /// 电池最大容量健康度百分比（0–100）。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub health_percent: Option<u8>,
    /// 预计剩余使用或充满分钟数。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub time_remaining_minutes: Option<u32>,
}

/// 单个活跃进程的资源快照。
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct ProcessEntry {
    /// 进程 ID。
    pub pid: i32,
    /// 进程展示名称。
    pub name: String,
    /// 相对机器总 CPU 容量的占比（0–100）；未采样窗口时为 `None`。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub cpu_percent: Option<f64>,
    /// 物理常驻内存字节数（RSS）。
    pub memory_bytes: u64,
}

/// `delta` 字节在 `elapsed_ms` 毫秒内的每秒速率。
#[must_use]
pub fn bytes_per_second(delta_bytes: u64, elapsed_ms: u64) -> Option<u64> {
    if elapsed_ms == 0 {
        return None;
    }
    let scaled = u128::from(delta_bytes)
        .saturating_mul(1_000)
        .checked_div(u128::from(elapsed_ms))?;
    u64::try_from(scaled).ok().or(Some(u64::MAX))
}
