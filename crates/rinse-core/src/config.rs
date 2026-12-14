//! 持久化配置契约与纯校验规则。
//!
//! 这里不接触真实磁盘：读写由平台层实现 [`ConfigStore`]，本模块只负责
//! 默认值、路径规范化与周期夹取，保证 CLI、SwiftUI 与未来后台任务共用一份事实源。

use std::path::{Component, Path, PathBuf};

use serde::{Deserialize, Serialize};

/// 当前配置 schema 版本。
pub const CONFIG_SCHEMA_VERSION: u32 = 1;

/// 默认清理档位偏好。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum DefaultPanelPreference {
    /// 智能投放。
    #[default]
    Auto,
    /// 快洗。
    Quick,
    /// 标准洗。
    Standard,
    /// 强力洗。
    Heavy,
    /// 轻柔洗。
    Delicate,
}

/// 定时只读扫描配置。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ScheduleConfig {
    /// 是否启用定时只读扫描。
    #[serde(default)]
    pub enabled: bool,
    /// 扫描间隔（小时），持久化前夹取到 24–720。
    #[serde(default = "default_interval_hours")]
    pub interval_hours: u32,
    /// 定时扫描使用的档位偏好。
    #[serde(default)]
    pub panel: DefaultPanelPreference,
}

/// `ScheduleConfig::interval_hours` 的默认值（每周一次）。
#[must_use]
pub const fn default_interval_hours() -> u32 {
    168
}

impl Default for ScheduleConfig {
    fn default() -> Self {
        Self {
            enabled: false,
            interval_hours: default_interval_hours(),
            panel: DefaultPanelPreference::Auto,
        }
    }
}

/// 用户级 Rinse 配置。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct RinseConfig {
    /// 配置 schema 版本。
    #[serde(default = "default_schema_version")]
    pub schema_version: u32,
    /// 默认清理档位偏好。
    #[serde(default)]
    pub default_panel: DefaultPanelPreference,
    /// 全局排除路径白名单。
    #[serde(default)]
    pub excluded_paths: Vec<PathBuf>,
    /// 扫描或清理完成后是否播放提示音。
    #[serde(default = "default_true")]
    pub sound_enabled: bool,
    /// 定时只读扫描配置。
    #[serde(default)]
    pub schedule: ScheduleConfig,
}

/// `RinseConfig::schema_version` 的默认值。
#[must_use]
pub const fn default_schema_version() -> u32 {
    CONFIG_SCHEMA_VERSION
}

const fn default_true() -> bool {
    true
}

impl Default for RinseConfig {
    fn default() -> Self {
        Self {
            schema_version: CONFIG_SCHEMA_VERSION,
            default_panel: DefaultPanelPreference::Auto,
            excluded_paths: Vec::new(),
            sound_enabled: true,
            schedule: ScheduleConfig::default(),
        }
    }
}

impl RinseConfig {
    /// 展开波浪号、规范化路径、去重排序并夹取周期。
    ///
    /// # Errors
    ///
    /// 排除路径为空、含 `..`、为相对路径或无法规范化时返回
    /// [`ConfigError::InvalidPath`]。
    pub fn normalize_and_validate(&mut self, home: &Path) -> Result<(), ConfigError> {
        self.schema_version = CONFIG_SCHEMA_VERSION;
        self.schedule.interval_hours = self.schedule.interval_hours.clamp(24, 720);
        let mut paths = std::collections::BTreeSet::new();
        for raw in &self.excluded_paths {
            paths.insert(normalize_excluded_path(raw, home)?);
        }
        self.excluded_paths = paths.into_iter().collect();
        Ok(())
    }
}

/// 把一条排除路径规范化成绝对、无 `..` 的路径。
///
/// # Errors
///
/// 空路径、相对路径、含 `..` 或无法落在绝对根上的路径返回
/// [`ConfigError::InvalidPath`]。
pub fn normalize_excluded_path(raw: &Path, home: &Path) -> Result<PathBuf, ConfigError> {
    let text = raw.to_string_lossy();
    if text.trim().is_empty() {
        return Err(ConfigError::InvalidPath("排除路径不能为空".to_owned()));
    }
    let expanded = if text == "~" {
        home.to_path_buf()
    } else if let Some(rest) = text.strip_prefix("~/") {
        home.join(rest)
    } else {
        raw.to_path_buf()
    };
    if !expanded.is_absolute() {
        return Err(ConfigError::InvalidPath(format!(
            "排除路径必须是绝对路径：{}",
            raw.display()
        )));
    }
    let mut normalized = PathBuf::from("/");
    for component in expanded.components() {
        match component {
            Component::RootDir => {}
            Component::CurDir => {}
            Component::Normal(part) => normalized.push(part),
            Component::ParentDir => {
                return Err(ConfigError::InvalidPath(format!(
                    "排除路径不能包含 ..：{}",
                    raw.display()
                )));
            }
            Component::Prefix(_) => {
                return Err(ConfigError::InvalidPath(format!(
                    "不支持的排除路径：{}",
                    raw.display()
                )));
            }
        }
    }
    if normalized == Path::new("/") {
        return Err(ConfigError::InvalidPath("不能排除整个根目录".to_owned()));
    }
    Ok(normalized)
}

/// 判断路径是否命中排除项本身或其后代。
///
/// APFS 的 `/System/Volumes/Data` 是根卷的数据分支：先映射回 `/` 视角再比较，
/// 避免全盘扫描的绝对路径与用户选择的 `/Users/...` 路径失配。
#[must_use]
pub fn is_path_excluded(path: &Path, excluded_paths: &[PathBuf]) -> bool {
    let candidate = policy_path(path);
    excluded_paths.iter().any(|excluded| {
        let excluded = policy_path(excluded);
        candidate == excluded || candidate.starts_with(excluded)
    })
}

/// 把 APFS 数据卷路径映射到根卷视角。
fn policy_path(path: &Path) -> PathBuf {
    let Some(rest) = path.strip_prefix("/System/Volumes/Data").ok() else {
        return path.to_path_buf();
    };
    if rest.as_os_str().is_empty() {
        PathBuf::from("/")
    } else {
        PathBuf::from("/").join(rest)
    }
}

/// 配置读取或写入失败的原因。
#[derive(Debug, thiserror::Error)]
pub enum ConfigError {
    /// 路径不符合白名单规则。
    #[error("配置路径非法：{0}")]
    InvalidPath(String),
    /// 配置文件损坏，保留原文件供用户恢复默认。
    #[error("配置文件损坏：{0}")]
    Corrupted(String),
    /// 平台 I/O 失败。
    #[error("配置文件读写失败：{0}")]
    Io(String),
}

/// 配置持久化端口。
pub trait ConfigStore: Send + Sync {
    /// 读取配置；文件不存在时返回 `Ok(None)`。
    ///
    /// # Errors
    ///
    /// 文件存在但不可读或 JSON 损坏时返回 [`ConfigError`]。
    fn load(&self, home: &Path) -> Result<Option<RinseConfig>, ConfigError>;

    /// 原子写入配置。
    ///
    /// # Errors
    ///
    /// 目录创建、写入、`fsync` 或 `rename` 失败时返回 [`ConfigError`]。
    fn save(&self, home: &Path, config: &RinseConfig) -> Result<(), ConfigError>;
}

#[cfg(test)]
mod tests {
    use std::path::PathBuf;

    use super::{
        CONFIG_SCHEMA_VERSION, ConfigError, RinseConfig, ScheduleConfig, is_path_excluded,
    };

    #[test]
    fn defaults_are_stable() {
        let config = RinseConfig::default();
        assert_eq!(config.schema_version, CONFIG_SCHEMA_VERSION);
        assert!(config.sound_enabled);
        assert_eq!(config.schedule.interval_hours, 168);
        assert!(!config.schedule.enabled);
    }

    #[test]
    fn missing_json_fields_fall_back() {
        let config: RinseConfig = serde_json::from_str(r#"{"sound_enabled":false}"#)
            .expect("defaults should deserialize");
        assert!(!config.sound_enabled);
        assert_eq!(config.schedule, ScheduleConfig::default());
        assert_eq!(config.schema_version, CONFIG_SCHEMA_VERSION);
    }

    #[test]
    fn normalizes_tilde_dedupes_and_clamps() {
        let home = PathBuf::from("/Users/alice");
        let mut config = RinseConfig {
            excluded_paths: vec![
                PathBuf::from("~/Downloads/Archive/"),
                PathBuf::from("/Users/alice/Downloads/Archive"),
                PathBuf::from("/tmp/cache"),
            ],
            schedule: ScheduleConfig {
                interval_hours: 1,
                ..ScheduleConfig::default()
            },
            ..RinseConfig::default()
        };
        config.normalize_and_validate(&home).expect("valid");
        assert_eq!(
            config.excluded_paths,
            vec![
                PathBuf::from("/Users/alice/Downloads/Archive"),
                PathBuf::from("/tmp/cache"),
            ]
        );
        assert_eq!(config.schedule.interval_hours, 24);
        config.schedule.interval_hours = 10_000;
        config.normalize_and_validate(&home).expect("valid");
        assert_eq!(config.schedule.interval_hours, 720);
    }

    #[test]
    fn rejects_invalid_paths() {
        let home = PathBuf::from("/Users/alice");
        for raw in ["relative/path", "/tmp/../etc", "~/../secret", ""] {
            let mut config = RinseConfig {
                excluded_paths: vec![PathBuf::from(raw)],
                ..RinseConfig::default()
            };
            assert!(matches!(
                config.normalize_and_validate(&home),
                Err(ConfigError::InvalidPath(_))
            ));
        }
    }

    #[test]
    fn apfs_data_volume_prefix_matches_root_view() {
        let excluded = vec![PathBuf::from("/Users/alice/Downloads")];
        assert!(is_path_excluded(
            &PathBuf::from("/System/Volumes/Data/Users/alice/Downloads/big.zip"),
            &excluded
        ));
        assert!(is_path_excluded(
            &PathBuf::from("/Users/alice/Downloads"),
            &excluded
        ));
    }

    #[test]
    fn excluded_prefix_does_not_match_sibling_name() {
        let excluded = vec![PathBuf::from("/Users/alice/Downloads")];
        assert!(!is_path_excluded(
            &PathBuf::from("/Users/alice/Downloads2/file.zip"),
            &excluded
        ));
    }
}
