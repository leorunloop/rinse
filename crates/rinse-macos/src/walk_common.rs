//! 两个 walker（`fast_walk` / `portable_walk`）共享的聚合结构与告警工具。
//!
//! 放在独立模块里，保证快慢实现共用同一套计数与时间口径，不会各自漂移。

use std::path::Path;
use std::time::Instant;

use rinse_core::ChildSummary;

/// 逐条记录不可读目录的条数上限；超出后只计数，避免 JSON 被几百条警告撑爆。
pub(crate) const MAX_WARNINGS: usize = 20;

/// 一棵子树的聚合结果。
#[derive(Debug, Default)]
pub(crate) struct Agg {
    pub(crate) files: u64,
    pub(crate) dirs: u64,
    pub(crate) bytes: u64,
    pub(crate) oldest_unix: Option<u64>,
    pub(crate) newest_unix: Option<u64>,
    /// 只有根目录层需要：一级子项的汇总，供 UI 展示「哪几块最占地方」。
    pub(crate) children: Vec<ChildSummary>,
}

impl Agg {
    pub(crate) fn merge(&mut self, other: Self) {
        self.files = self.files.saturating_add(other.files);
        self.dirs = self.dirs.saturating_add(other.dirs);
        self.bytes = self.bytes.saturating_add(other.bytes);
        self.oldest_unix = min_opt(self.oldest_unix, other.oldest_unix);
        self.newest_unix = max_opt(self.newest_unix, other.newest_unix);
        self.children.extend(other.children);
    }

    /// 记一次文件的修改时间，维护最小/最大值。
    pub(crate) fn note_time(&mut self, unix: Option<u64>) {
        let Some(seconds) = unix else {
            return;
        };
        self.oldest_unix = Some(self.oldest_unix.map_or(seconds, |cur| cur.min(seconds)));
        self.newest_unix = Some(self.newest_unix.map_or(seconds, |cur| cur.max(seconds)));
    }

    /// 生成一条一级子项汇总。
    pub(crate) fn child_summary(&self, path: std::path::PathBuf) -> ChildSummary {
        ChildSummary {
            path,
            files: self.files,
            bytes: self.bytes,
            oldest_unix: self.oldest_unix,
            newest_unix: self.newest_unix,
        }
    }
}

pub(crate) fn min_opt(a: Option<u64>, b: Option<u64>) -> Option<u64> {
    match (a, b) {
        (Some(left), Some(right)) => Some(left.min(right)),
        (Some(value), None) | (None, Some(value)) => Some(value),
        (None, None) => None,
    }
}

pub(crate) fn max_opt(a: Option<u64>, b: Option<u64>) -> Option<u64> {
    match (a, b) {
        (Some(left), Some(right)) => Some(left.max(right)),
        (Some(value), None) | (None, Some(value)) => Some(value),
        (None, None) => None,
    }
}

/// 文件系统的修改时间 → Unix 秒；取不到或早于 epoch 时返回 `None`。
pub(crate) fn modified_unix(meta: &std::fs::Metadata) -> Option<u64> {
    meta.modified()
        .ok()?
        .duration_since(std::time::UNIX_EPOCH)
        .ok()
        .map(|duration| duration.as_secs())
}

/// 记一条不可读告警（超出上限后静默丢弃，计数仍由调用方维护）。
pub(crate) fn push_warning(warnings: &mut Vec<String>, path: &Path, detail: &str) {
    if warnings.len() < MAX_WARNINGS {
        warnings.push(format!("无法读取 {}：{detail}", path.display()));
    }
}

/// 把「实际不可读目录数」与「已记录告警」拼成最终 `warnings`。
pub(crate) fn finish_warnings(unreadable: u64, mut warnings: Vec<String>) -> Vec<String> {
    let listed = warnings.len() as u64;
    if unreadable > listed {
        warnings.push(format!(
            "另有 {} 个目录不可读，未逐条列出",
            unreadable - listed
        ));
    }
    warnings
}

/// 遍历耗时（毫秒），不 panic。
pub(crate) fn finished_elapsed_ms(start: Instant) -> u64 {
    u64::try_from(start.elapsed().as_millis()).unwrap_or(u64::MAX)
}
