//! 状态与内存报告的数据结构。
//!
//! 数据由 `rinse-macos` 采集，结构定义在这里，因此 CLI、FFI、未来的 SwiftUI
//! 共用同一份契约。

use std::path::PathBuf;

use serde::{Deserialize, Serialize};

use crate::model::{FdaState, PressureLevel, SCHEMA_VERSION, unix_now};

/// 磁盘容量。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct DiskStat {
    pub total_bytes: u64,
    pub free_bytes: u64,
    pub volume: String,
}

impl DiskStat {
    #[must_use]
    pub fn free_percent(&self) -> f64 {
        if self.total_bytes == 0 {
            0.0
        } else {
            self.free_bytes as f64 * 100.0 / self.total_bytes as f64
        }
    }
}

/// 内存与 swap 状态。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct MemoryStat {
    pub total_bytes: u64,
    /// 系统可用内存百分比（0–100）。
    pub free_percent: f64,
    pub swap_total_bytes: u64,
    pub swap_used_bytes: u64,
    pub pressure: PressureLevel,
}

impl MemoryStat {
    /// 由实测数据构造，并按空闲率与 swap 使用率推导压力等级。
    #[must_use]
    pub fn new(
        total_bytes: u64,
        free_percent: f64,
        swap_total_bytes: u64,
        swap_used_bytes: u64,
    ) -> Self {
        let swap_ratio = Self::ratio(swap_used_bytes, swap_total_bytes);
        let pressure = if free_percent < 10.0 || swap_ratio > 0.85 {
            PressureLevel::Critical
        } else if free_percent < 20.0 || swap_ratio > 0.50 {
            PressureLevel::Warning
        } else {
            PressureLevel::Normal
        };
        Self {
            total_bytes,
            free_percent,
            swap_total_bytes,
            swap_used_bytes,
            pressure,
        }
    }

    #[must_use]
    pub fn swap_used_percent(&self) -> f64 {
        Self::ratio(self.swap_used_bytes, self.swap_total_bytes) * 100.0
    }

    fn ratio(used: u64, total: u64) -> f64 {
        if total == 0 {
            0.0
        } else {
            used as f64 / total as f64
        }
    }
}

/// `rinse status` 的载荷。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct StatusReport {
    pub schema_version: u32,
    pub generated_at_unix: u64,
    pub home: PathBuf,
    pub disk: DiskStat,
    pub memory: MemoryStat,
    pub full_disk_access: FdaState,
}

impl StatusReport {
    #[must_use]
    pub fn new(
        home: PathBuf,
        disk: DiskStat,
        memory: MemoryStat,
        full_disk_access: FdaState,
    ) -> Self {
        Self {
            schema_version: SCHEMA_VERSION,
            generated_at_unix: unix_now(),
            home,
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
        "本报告只读取内存空闲率与 swap 使用情况，不执行任何释放动作。".to_owned(),
        "内存压力偏高时，真正有效的是退出占用内存的应用或重启；M2 会提供退出建议，仍需逐项确认。"
            .to_owned(),
    ]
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
