//! 允许域校验：Rinse 只在 `$HOME` 之内动手。
//!
//! 这一层是安全底线，被三处调用：
//! 1. 平台目标表（护栏测试，防止有人把 `/Library` 写进注册表）；
//! 2. 规划器（扫描结果在入选前再校验一次，防御纵深）；
//! 3. 未来 M2 的执行器（真正写盘前最后一道）。

use std::path::{Component, Path, PathBuf};

/// 永远不允许触碰的系统区域。
///
/// 根 `/` 单独处理：它是所有路径的前缀，不能按前缀匹配。
pub const FORBIDDEN_ROOTS: &[&str] = &[
    "/System",
    "/Library",
    "/Applications",
    "/usr",
    "/bin",
    "/sbin",
    "/private",
    "/Volumes",
    "/cores",
    "/dev",
    "/etc",
    "/tmp",
    "/var",
];

/// 允许域校验的失败原因。
#[derive(Debug, Clone, PartialEq, Eq, thiserror::Error)]
pub enum ScopeError {
    /// 路径不是绝对路径，无法判断它落在哪里。
    #[error("路径必须是绝对路径：{0}")]
    RelativePath(PathBuf),
    /// 路径归一化后不在 home 之内。
    #[error("路径越出允许域：{path}（home={home}）")]
    OutsideHome {
        /// 归一化后的路径。
        path: PathBuf,
        /// 归一化后的 home。
        home: PathBuf,
    },
    /// home 本身就是危险的根（`/`、`/System` 等），整个允许域不成立。
    #[error("路径位于禁止区域：{0}")]
    Forbidden(PathBuf),
    /// 路径就是 home 自身：不允许把整个 home 当作清理目标。
    #[error("不允许把允许域根目录本身作为目标：{0}")]
    RootItself(PathBuf),
}

/// 禁止区域清单。
#[must_use]
pub fn forbidden_roots() -> &'static [&'static str] {
    FORBIDDEN_ROOTS
}

/// 纯词法归一化：消解 `.` 与 `..`，**不访问文件系统**（因此不会跟随符号链接）。
#[must_use]
pub fn normalize_lexical(path: &Path) -> PathBuf {
    let mut out = PathBuf::new();
    for comp in path.components() {
        match comp {
            Component::CurDir => {}
            Component::ParentDir => {
                // 不能把根目录弹掉；`/..` 仍是 `/`。
                out.pop();
            }
            other => out.push(other.as_os_str()),
        }
    }
    out
}

/// 路径是否落在禁止区域内。
///
/// 用于**目标表护栏**（静态断言：注册表里不许出现系统目录），不参与运行时
/// 的逐条路径判定——运行时只认「是否在 `$HOME` 之内」，见 [`ensure_under_home`]。
#[must_use]
pub fn is_forbidden(path: &Path) -> bool {
    if path == Path::new("/") {
        return true;
    }
    forbidden_roots().iter().any(|root| {
        let root = Path::new(root);
        path.starts_with(root)
    })
}

/// `$HOME` 本身是否是一个可接受的允许域根。
///
/// 拒绝 `/`、`/System`、`/Library` 这类自身就危险的 home（例如 `RINSE_HOME=/`），
/// 但不拒绝位于临时目录下的 home（测试 fixture 常落在 `/var/folders/...`）。
#[must_use]
pub fn is_sane_home(home: &Path) -> bool {
    let home = normalize_lexical(home);
    !home.as_os_str().is_empty()
        && home.is_absolute()
        && home != Path::new("/")
        && !forbidden_roots().iter().any(|root| home == Path::new(root))
}

/// 路径是否位于 `home` 之内（含等于判断，调用方自行排除相等情形）。
#[must_use]
pub fn is_under_home(home: &Path, path: &Path) -> bool {
    let home = normalize_lexical(home);
    let path = normalize_lexical(path);
    path.starts_with(&home)
}

/// 校验 `path` 落在 `home` 之内，返回归一化后的路径。
///
/// 判定只有一条：**必须在 `$HOME` 之内**。禁止根清单不在这里逐条比对，
/// 否则位于 `/var/folders/...` 的测试 fixture 会被整片判死；`home` 自身
/// 的危险性由 [`is_sane_home`] 兜住。
pub fn ensure_under_home(home: &Path, path: &Path) -> Result<PathBuf, ScopeError> {
    if !path.is_absolute() {
        return Err(ScopeError::RelativePath(path.to_path_buf()));
    }
    let home = normalize_lexical(home);
    let normalized = normalize_lexical(path);

    if !is_sane_home(&home) {
        return Err(ScopeError::Forbidden(home));
    }
    if normalized == home {
        return Err(ScopeError::RootItself(normalized));
    }
    if !normalized.starts_with(&home) {
        return Err(ScopeError::OutsideHome {
            path: normalized,
            home,
        });
    }
    Ok(normalized)
}
