//! 用例层错误。

use std::path::{Path, PathBuf};

use rinse_core::ConfigError;
use rinse_macos::PlatformError;

/// 用例执行失败的原因。
#[derive(Debug, thiserror::Error)]
pub enum EngineError {
    /// 扫描根不是绝对路径：允许域无从谈起，拒绝执行。
    #[error("home 必须是绝对路径：{}", .0.display())]
    RelativeHome(PathBuf),
    /// 允许域根不健全（`/`、`/System` 这类本身危险的位置）。
    #[error("允许域根不可用：{}", .0.display())]
    UnusableHome(PathBuf),
    /// 非 `home` 的路径参数不是绝对路径。
    #[error("路径必须是绝对路径：{}", .0.display())]
    RelativePath(PathBuf),
    /// 卸载目标越出独立卸载安全域。
    #[error("{0}")]
    UninstallScope(String),
    /// 清理/回滚执行失败。
    #[error("{0}")]
    Clean(String),
    /// 软件卸载执行/回滚失败。
    #[error("{0}")]
    Uninstall(String),
    /// 空间透视会话或扫描失败。
    #[error("{0}")]
    Space(String),
    /// 配置读取、校验或落盘失败。
    #[error(transparent)]
    Config(#[from] ConfigError),
    /// 待处理计划读取、校验或落盘失败。
    #[error(transparent)]
    PendingPlan(#[from] rinse_core::PendingPlanError),
    /// 平台层采集失败。
    #[error(transparent)]
    Platform(#[from] PlatformError),
}

/// 所有以扫描根为参数的用例共用的入口校验。
pub(crate) fn ensure_absolute_home(home: &Path) -> Result<(), EngineError> {
    if home.is_absolute() {
        Ok(())
    } else {
        Err(EngineError::RelativeHome(home.to_path_buf()))
    }
}
