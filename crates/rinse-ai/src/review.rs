//! 清理后离线复核（「漂洗」）：只消费脱敏的执行摘要，给出确定性中文建议。
//!
//! 这里不读文件、不联网、不执行动作；同样输入永远得到同样输出。

use rinse_core::ApplyReport;
use rinse_core::text::format_bytes;
use serde::{Deserialize, Serialize};

/// 脱敏后的单次清理执行摘要。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ApplyReviewInput {
    /// 清理范围展示名。
    pub scope_label: String,
    /// 成功移入废纸篓项数。
    pub trashed_count: usize,
    /// 成功移入废纸篓字节数。
    pub trashed_bytes: u64,
    /// 跳过项数。
    pub skipped_count: usize,
    /// 失败项数。
    pub failed_count: usize,
    /// 因应用占用跳过的字节数。
    pub busy_skipped_bytes: u64,
    /// 去重后的阻塞进程名。
    pub blocking_processes: Vec<String>,
    /// 因风险或保护规则跳过的项数。
    pub protected_skipped_count: usize,
}

impl ApplyReviewInput {
    /// 从清理报告与范围名构造摘要；只读取结构化计数与进程名。
    #[must_use]
    pub fn from_report(scope_label: &str, report: &ApplyReport) -> Self {
        use rinse_core::ApplySkipCode;
        let mut processes = Vec::new();
        let mut busy_bytes = 0_u64;
        let mut protected = 0_usize;
        for outcome in &report.outcomes {
            match outcome.skip_code {
                Some(ApplySkipCode::InUse) => {
                    busy_bytes = busy_bytes.saturating_add(outcome.bytes);
                    processes.extend(outcome.blocking_processes.iter().cloned());
                }
                Some(ApplySkipCode::RiskDenied) => protected += 1,
                _ => {}
            }
        }
        processes.sort();
        processes.dedup();
        Self {
            scope_label: scope_label.to_owned(),
            trashed_count: usize::try_from(report.trashed_count).unwrap_or(usize::MAX),
            trashed_bytes: report.trashed_bytes,
            skipped_count: usize::try_from(report.skipped_count).unwrap_or(usize::MAX),
            failed_count: usize::try_from(report.failed_count).unwrap_or(usize::MAX),
            busy_skipped_bytes: busy_bytes,
            blocking_processes: processes,
            protected_skipped_count: protected,
        }
    }
}

/// 清理后复核结论。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ApplyReviewAdvice {
    /// 策略标识。
    pub policy: String,
    /// 一行主结论。
    pub headline: String,
    /// 最多三条可操作建议。
    pub suggestions: Vec<String>,
}

/// 清理后复核策略。
pub trait ReviewPolicy {
    /// 根据脱敏摘要生成建议。
    fn review(&self, input: &ApplyReviewInput) -> ApplyReviewAdvice;
}

/// 离线启发式复核：不依赖模型、网络或系统状态。
#[derive(Debug, Default, Clone, Copy, PartialEq, Eq)]
pub struct HeuristicReviewPolicy;

impl ReviewPolicy for HeuristicReviewPolicy {
    fn review(&self, input: &ApplyReviewInput) -> ApplyReviewAdvice {
        if !input.blocking_processes.is_empty() {
            let names = input
                .blocking_processes
                .iter()
                .take(3)
                .cloned()
                .collect::<Vec<_>>()
                .join("、");
            let count = input.blocking_processes.len();
            return advice(
                format!(
                    "有 {count} 个进程正在占用，涉及 {names}；关闭后可再释放 {}。",
                    format_bytes(input.busy_skipped_bytes)
                ),
                vec![
                    "关闭占用这些文件的应用后重新扫描。".to_owned(),
                    "若文件仍在使用，可稍后再试。".to_owned(),
                    "已移入废纸篓的项仍可随时撤销。".to_owned(),
                ],
            );
        }
        if input.failed_count > 0 {
            return advice(
                format!(
                    "已移入废纸篓 {}，另有 {} 项执行失败，请检查权限或文件变化。",
                    format_bytes(input.trashed_bytes),
                    input.failed_count
                ),
                vec![
                    "刷新状态确认文件是否已被外部移动。".to_owned(),
                    "如权限有变化，重新授权后重扫。".to_owned(),
                ],
            );
        }
        if input.protected_skipped_count > 0 {
            return advice(
                format!(
                    "已按安全护栏保留 {} 项受保护内容，移入废纸篓 {}。",
                    input.protected_skipped_count,
                    format_bytes(input.trashed_bytes)
                ),
                vec!["保护项不会被清理；如确需处理，请使用对应应用的管理功能。".to_owned()],
            );
        }
        if input.trashed_count > 0 {
            return advice(
                format!(
                    "已释放 {}，共 {} 项移入废纸篓；清空废纸篓前仍可撤销。",
                    format_bytes(input.trashed_bytes),
                    input.trashed_count
                ),
                vec![
                    "确认无误后可在废纸篓中清空。".to_owned(),
                    "如需恢复，使用「撤销本次清理」。".to_owned(),
                ],
            );
        }
        advice(
            "本次没有可清理项。".to_owned(),
            vec!["调整档位或检查排除列表后重新扫描。".to_owned()],
        )
    }
}

fn advice(headline: String, mut suggestions: Vec<String>) -> ApplyReviewAdvice {
    suggestions.truncate(3);
    ApplyReviewAdvice {
        policy: "heuristic".to_owned(),
        headline,
        suggestions,
    }
}

#[cfg(test)]
mod tests {
    use rinse_core::{ApplyOutcome, ApplyReport, ApplySkipCode, ApplyStatus, Risk, SCHEMA_VERSION};

    use super::{ApplyReviewInput, HeuristicReviewPolicy, ReviewPolicy};

    fn report(outcomes: Vec<ApplyOutcome>) -> ApplyReport {
        ApplyReport {
            schema_version: SCHEMA_VERSION,
            batch_id: "test".to_owned(),
            journal_path: "/tmp/j".into(),
            completed_at_unix: 0,
            trashed_count: outcomes
                .iter()
                .filter(|outcome| outcome.status == ApplyStatus::Trashed)
                .count() as u64,
            trashed_bytes: 1024,
            skipped_count: outcomes
                .iter()
                .filter(|outcome| outcome.status == ApplyStatus::Skipped)
                .count() as u64,
            failed_count: outcomes
                .iter()
                .filter(|outcome| outcome.status == ApplyStatus::Failed)
                .count() as u64,
            outcomes,
        }
    }

    fn outcome(status: ApplyStatus, code: Option<ApplySkipCode>) -> ApplyOutcome {
        ApplyOutcome {
            finding_id: "f".to_owned(),
            path: "/tmp/f".into(),
            status,
            bytes: 1024,
            trashed_path: None,
            reason: None,
            skip_code: code,
            blocking_processes: if code == Some(ApplySkipCode::InUse) {
                vec!["Xcode".to_owned()]
            } else {
                Vec::new()
            },
        }
    }

    #[test]
    fn reports_busy_processes() {
        let input = ApplyReviewInput::from_report(
            "快洗",
            &report(vec![outcome(
                ApplyStatus::Skipped,
                Some(ApplySkipCode::InUse),
            )]),
        );
        let advice = HeuristicReviewPolicy.review(&input);
        assert!(advice.headline.contains("Xcode"));
        assert_eq!(advice.policy, "heuristic");
    }

    #[test]
    fn reports_failure_and_protection_and_success() {
        for (outcome, expected) in [
            (outcome(ApplyStatus::Failed, None), "失败"),
            (
                outcome(ApplyStatus::Skipped, Some(ApplySkipCode::RiskDenied)),
                "保护",
            ),
            (outcome(ApplyStatus::Trashed, None), "已释放"),
        ] {
            let advice = HeuristicReviewPolicy.review(&ApplyReviewInput::from_report(
                "标准洗",
                &report(vec![outcome]),
            ));
            assert!(advice.headline.contains(expected));
            assert!(advice.suggestions.len() <= 3);
        }
    }

    #[test]
    fn unused_risk_import_keeps_serde_model_compiling() {
        let _ = Risk::Safe;
    }
}
