//! 定时只读扫描产出的轻量待处理计划契约。

#![forbid(unsafe_code)]

use std::path::Path;

use serde::{Deserialize, Serialize};

use crate::config::DefaultPanelPreference;

/// 待处理计划 schema 版本。
pub const PENDING_PLAN_SCHEMA_VERSION: u32 = 1;

/// 默认最短新鲜度窗口（小时）：即使间隔为 24 小时，也至少保留 48 小时供用户看到。
pub const MIN_PENDING_FRESHNESS_HOURS: u32 = 48;

const fn default_pending_schema_version() -> u32 {
    PENDING_PLAN_SCHEMA_VERSION
}

/// 定时只读扫描产出的轻量摘要（落在 `pending_plan.json`）。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct PendingPlanSnapshot {
    /// schema 版本；当前为 1。
    #[serde(default = "default_pending_schema_version")]
    pub schema_version: u32,
    /// 本次后台扫描完成时的 Unix 时间戳（秒）。
    #[serde(default)]
    pub run_at_unix: u64,
    /// 本次扫描使用的档位偏好。
    #[serde(default)]
    pub panel: DefaultPanelPreference,
    /// 实际执行扫描所落地的具体面板名。
    #[serde(default)]
    pub resolved_panel: String,
    /// 可回收总字节数。
    #[serde(default)]
    pub reclaimable_bytes: u64,
    /// 可回收条目总数。
    #[serde(default)]
    pub item_count: usize,
    /// Safe 级别可回收字节数。
    #[serde(default)]
    pub safe_bytes: u64,
    /// Caution 级别可回收字节数。
    #[serde(default)]
    pub caution_bytes: u64,
    /// 扫描过程中的非致命告警。
    #[serde(default)]
    pub warnings: Vec<String>,
    /// 用户是否已在主 App 中忽略该条提醒。
    #[serde(default)]
    pub dismissed: bool,
    /// 本次扫描失败时的简洁中文错误。
    #[serde(default)]
    pub last_error: Option<String>,
}

impl Default for PendingPlanSnapshot {
    fn default() -> Self {
        Self {
            schema_version: PENDING_PLAN_SCHEMA_VERSION,
            run_at_unix: 0,
            panel: DefaultPanelPreference::Auto,
            resolved_panel: String::new(),
            reclaimable_bytes: 0,
            item_count: 0,
            safe_bytes: 0,
            caution_bytes: 0,
            warnings: Vec::new(),
            dismissed: false,
            last_error: None,
        }
    }
}

impl PendingPlanSnapshot {
    /// 有效期是否已超过 `max(interval_hours, 48)` 小时。
    #[must_use]
    pub fn is_expired(&self, now_unix: u64, interval_hours: u32) -> bool {
        if now_unix < self.run_at_unix {
            return false;
        }
        let hours = u64::from(interval_hours.max(MIN_PENDING_FRESHNESS_HOURS));
        now_unix.saturating_sub(self.run_at_unix) > hours.saturating_mul(3_600)
    }

    /// 是否应在概览页展示为可操作提醒。
    #[must_use]
    pub fn is_actionable(&self, now_unix: u64, interval_hours: u32) -> bool {
        !self.dismissed
            && self.last_error.is_none()
            && self.item_count > 0
            && self.reclaimable_bytes > 0
            && !self.is_expired(now_unix, interval_hours)
    }
}

/// 待处理计划存储错误。
#[derive(Debug, thiserror::Error)]
pub enum PendingPlanError {
    /// 文件内容不是合法 JSON 或字段类型不符。
    #[error("待处理计划损坏：{0}")]
    Corrupted(String),
    /// 文件系统读写失败。
    #[error("待处理计划读写失败：{0}")]
    Io(String),
}

/// 待处理计划的存储端口。
pub trait PendingPlanStore {
    /// 读取摘要；文件不存在返回 `Ok(None)`。
    fn load(&self, home: &Path) -> Result<Option<PendingPlanSnapshot>, PendingPlanError>;
    /// 原子保存摘要。
    fn save(&self, home: &Path, snapshot: &PendingPlanSnapshot) -> Result<(), PendingPlanError>;
}

#[cfg(test)]
mod tests {
    use super::{MIN_PENDING_FRESHNESS_HOURS, PendingPlanSnapshot};

    #[test]
    fn defaults_decode() {
        let snapshot: PendingPlanSnapshot = serde_json::from_str("{}").expect("decode");
        assert_eq!(snapshot.schema_version, 1);
        assert_eq!(snapshot.reclaimable_bytes, 0);
        assert!(!snapshot.dismissed);
        assert!(snapshot.last_error.is_none());
    }

    #[test]
    fn freshness_boundary_and_clock_rollback() {
        let snapshot = PendingPlanSnapshot {
            run_at_unix: 1_000,
            ..PendingPlanSnapshot::default()
        };
        let boundary = 1_000 + u64::from(MIN_PENDING_FRESHNESS_HOURS) * 3_600;
        assert!(!snapshot.is_expired(boundary, 24));
        assert!(snapshot.is_expired(boundary + 1, 24));
        assert!(!snapshot.is_expired(999, 24));
        assert!(snapshot.is_expired(1_000 + 169 * 3_600, 168));
    }

    #[test]
    fn actionable_requires_fresh_nonempty_success() {
        let snapshot = PendingPlanSnapshot {
            run_at_unix: 100,
            item_count: 1,
            reclaimable_bytes: 10,
            ..PendingPlanSnapshot::default()
        };
        assert!(snapshot.is_actionable(200, 168));
        assert!(
            !PendingPlanSnapshot {
                dismissed: true,
                ..snapshot.clone()
            }
            .is_actionable(200, 168)
        );
        assert!(
            !PendingPlanSnapshot {
                last_error: Some("x".to_owned()),
                ..snapshot.clone()
            }
            .is_actionable(200, 168)
        );
        assert!(
            !PendingPlanSnapshot {
                item_count: 0,
                ..snapshot.clone()
            }
            .is_actionable(200, 168)
        );
        assert!(
            !PendingPlanSnapshot {
                reclaimable_bytes: 0,
                ..snapshot
            }
            .is_actionable(200, 168)
        );
    }
}
