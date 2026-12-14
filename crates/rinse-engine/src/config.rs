//! 配置读取/保存与清理后复核两个用例。
//!
//! 配置永远先规范化再落盘；读取失败不会静默覆盖原文件。

use std::path::PathBuf;

use rinse_ai::{ApplyReviewAdvice, ApplyReviewInput, HeuristicReviewPolicy, ReviewPolicy};
use rinse_core::{ApplyReport, ConfigStore, RinseConfig};
use rinse_macos::FileConfigStore;
use serde::Deserialize;

use crate::EngineError;
use crate::error::ensure_absolute_home;

/// 读取配置的请求。
#[derive(Debug, Clone, Deserialize)]
pub struct LoadConfigRequest {
    /// 用户主目录。
    pub home: PathBuf,
}

/// 保存配置的请求。
#[derive(Debug, Clone, Deserialize)]
pub struct SaveConfigRequest {
    /// 用户主目录。
    pub home: PathBuf,
    /// 完整配置。
    pub config: RinseConfig,
}

/// 清理后复核请求。
#[derive(Debug, Clone)]
pub struct ReviewRequest {
    /// 清理范围展示名。
    pub scope_label: String,
    /// 原清理报告。
    pub report: ApplyReport,
}

/// 读取用户配置；文件不存在返回默认值。
///
/// # Errors
///
/// home 非法、配置损坏或不可读时返回错误。
pub fn load_config(home: &std::path::Path) -> Result<RinseConfig, EngineError> {
    ensure_absolute_home(home)?;
    let mut config = FileConfigStore.load(home)?.unwrap_or_default();
    config.normalize_and_validate(home)?;
    Ok(config)
}

/// 保存用户配置（规范化后原子替换）。
///
/// # Errors
///
/// home 非法、路径非法或写入失败时返回错误。
pub fn save_config(
    home: &std::path::Path,
    config: &RinseConfig,
) -> Result<RinseConfig, EngineError> {
    ensure_absolute_home(home)?;
    let mut normalized = config.clone();
    normalized.normalize_and_validate(home)?;
    FileConfigStore.save(home, &normalized)?;
    Ok(normalized)
}

/// 从清理报告生成离线复核建议。
#[must_use]
pub fn review_clean(scope_label: &str, report: &ApplyReport) -> ApplyReviewAdvice {
    let input = ApplyReviewInput::from_report(scope_label, report);
    HeuristicReviewPolicy.review(&input)
}

/// 直接按已聚合的复核输入生成建议，供 FFI 避免回传完整清理报告。
#[must_use]
pub fn review_clean_input(input: &ApplyReviewInput) -> ApplyReviewAdvice {
    HeuristicReviewPolicy.review(input)
}

#[cfg(test)]
mod tests {
    use rinse_testkit::FixtureHome;

    use super::{load_config, review_clean, save_config};

    #[test]
    fn default_without_file() {
        let home = FixtureHome::empty();
        let config = load_config(home.path()).expect("default");
        assert_eq!(config.schema_version, 1);
        assert!(config.sound_enabled);
    }

    #[test]
    fn saves_and_reads_back() {
        let home = FixtureHome::empty();
        let mut config = load_config(home.path()).expect("default");
        config.sound_enabled = false;
        save_config(home.path(), &config).expect("save");
        assert!(!load_config(home.path()).expect("load").sound_enabled);
    }

    #[test]
    fn review_uses_report() {
        let report = rinse_core::ApplyReport {
            schema_version: rinse_core::SCHEMA_VERSION,
            batch_id: "b".to_owned(),
            journal_path: "/tmp/j".into(),
            completed_at_unix: 0,
            trashed_count: 1,
            trashed_bytes: 1024,
            skipped_count: 0,
            failed_count: 0,
            outcomes: Vec::new(),
        };
        let advice = review_clean("快洗", &report);
        assert!(advice.headline.contains("已释放"));
    }
}
