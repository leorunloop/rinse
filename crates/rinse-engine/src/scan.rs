//! 扫描用例：选档 → 遍历目标表 → 裁定成计划。

use std::path::PathBuf;

use rinse_core::{Panel, Plan, PlanConfig, WalkOptions, build, scan};
use rinse_macos::{FastWalker, PortableWalker, status_for, targets_for};
use serde::Deserialize;

use crate::dispatch::resolve_dispatch;
use crate::error::{EngineError, ensure_absolute_home};

/// 档位怎么定：指定一个，或交给策略。
///
/// 字符串写法（`quick` / `standard` / `heavy` / `delicate` / `auto`）就是它在
/// 命令行与 C ABI 请求里的写法。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum PanelChoice {
    /// 快洗。
    Quick,
    /// 标准洗。
    Standard,
    /// 强力洗。
    Heavy,
    /// 轻柔洗。
    Delicate,
    /// 由策略按磁盘与内存状态选档。
    #[default]
    Auto,
}

impl PanelChoice {
    /// 显式档位返回 `Some`；`Auto` 返回 `None`，交给策略决定。
    #[must_use]
    pub const fn explicit(self) -> Option<Panel> {
        match self {
            Self::Quick => Some(Panel::Quick),
            Self::Standard => Some(Panel::Standard),
            Self::Heavy => Some(Panel::Heavy),
            Self::Delicate => Some(Panel::Delicate),
            Self::Auto => None,
        }
    }
}

/// 用哪个遍历实现。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum WalkerChoice {
    /// `getattrlistbulk` 快路径。
    #[default]
    Fast,
    /// `walkdir` 参考实现：用于对照与兼容排查。
    Portable,
}

/// 一次扫描的全部入参。
#[derive(Debug, Clone)]
pub struct ScanRequest {
    /// 扫描根（绝对路径）：只会扫描它之内的目标。
    pub home: PathBuf,
    /// 档位。
    pub panel: PanelChoice,
    /// 遍历实现。
    pub walker: WalkerChoice,
    /// 整次扫描的总时间预算（秒），在各目标之间递减分配；`None` 表示不限制。
    pub max_seconds: Option<u64>,
    /// 是否向 stderr 输出进度行（只有快遍历支持）。
    pub progress: bool,
    /// 仅扫描指定的目标 ID 列表；为空时遍历全部目标（供单域按需补扫使用）。
    pub target_ids: Vec<String>,
}

impl ScanRequest {
    /// 只给扫描根，其余取默认：自动选档、快遍历、不限时、不输出进度。
    #[must_use]
    pub fn new(home: PathBuf) -> Self {
        Self {
            home,
            panel: PanelChoice::default(),
            walker: WalkerChoice::default(),
            max_seconds: None,
            progress: false,
            target_ids: Vec::new(),
        }
    }
}

/// 扫描并裁定，产出计划。
///
/// 扫描根非法会失败；用户配置损坏时降级为不排除任何路径并写入警告，
/// 其余问题也都降级进计划本身：
/// 读不了的目标进 `scan.warnings`，自动选档读不到系统状态则退回标准洗并写明理由。
pub fn plan_scan(request: &ScanRequest) -> Result<Plan, EngineError> {
    ensure_absolute_home(&request.home)?;

    let (panel, dispatch) = resolve_dispatch(request.panel, || status_for(&request.home));
    let options = WalkOptions {
        max_seconds: request.max_seconds,
        progress: request.progress,
        ..WalkOptions::default()
    };
    let mut targets = targets_for(&request.home);
    if !request.target_ids.is_empty() {
        targets.retain(|target| {
            request
                .target_ids
                .iter()
                .any(|id| id.as_str() == target.id.as_str())
        });
    }
    let (excluded_paths, config_warning) = match crate::config::load_config(&request.home) {
        Ok(config) => (config.excluded_paths, None),
        Err(error) => (
            Vec::new(),
            Some(format!("配置读取失败，已暂时忽略排除路径：{error}")),
        ),
    };
    let mut outcome = match request.walker {
        WalkerChoice::Fast => scan(&targets, &FastWalker, panel, &options),
        WalkerChoice::Portable => scan(&targets, &PortableWalker, panel, &options),
    };
    if let Some(warning) = config_warning {
        outcome.stats.warnings.push(warning);
    }

    let config = PlanConfig {
        excluded_paths,
        ..PlanConfig::for_panel(panel)
    };
    Ok(build(
        &request.home,
        outcome.findings,
        &config,
        dispatch,
        outcome.stats,
    ))
}
