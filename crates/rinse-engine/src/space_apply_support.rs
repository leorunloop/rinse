//! 空间清理报告的小型构造与重算辅助。

use rinse_core::space::SpaceApplyCandidate;
use rinse_core::unix_now;
use rinse_core::{ApplyOutcome, ApplyReport, ApplySkipCode, ApplyStatus};

/// 构造没有执行项时的空报告。
pub(super) fn empty_apply_report() -> ApplyReport {
    ApplyReport {
        schema_version: rinse_core::SCHEMA_VERSION,
        batch_id: String::new(),
        journal_path: std::path::PathBuf::new(),
        completed_at_unix: unix_now(),
        trashed_count: 0,
        trashed_bytes: 0,
        skipped_count: 0,
        failed_count: 0,
        outcomes: Vec::new(),
    }
}

/// 构造单个被跳过的空间节点结果。
pub(super) fn skipped_outcome(
    finding_id: String,
    candidate: &SpaceApplyCandidate,
    reason: &str,
    skip_code: Option<ApplySkipCode>,
) -> ApplyOutcome {
    ApplyOutcome {
        finding_id,
        path: candidate.path.clone(),
        status: ApplyStatus::Skipped,
        bytes: candidate.alloc_bytes,
        trashed_path: None,
        reason: Some(reason.to_owned()),
        skip_code,
        blocking_processes: Vec::new(),
    }
}

/// 按最终 outcomes 重算四项计数。
pub(super) fn recount_apply(report: &mut ApplyReport) {
    report.trashed_count = 0;
    report.trashed_bytes = 0;
    report.skipped_count = 0;
    report.failed_count = 0;
    for outcome in &report.outcomes {
        match outcome.status {
            ApplyStatus::Trashed => {
                report.trashed_count += 1;
                report.trashed_bytes = report.trashed_bytes.saturating_add(outcome.bytes);
            }
            ApplyStatus::Skipped => report.skipped_count += 1,
            ApplyStatus::Failed => report.failed_count += 1,
        }
    }
}
