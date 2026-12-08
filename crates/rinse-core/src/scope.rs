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

// ── 软件卸载的独立安全域（阶段 1，只读） ────────────────────────────────────
//
// `ensure_under_home` 继续是**一键清理**的唯一允许域，一个字都不改。
// 软件卸载需要 `/Applications` 与 `/Library` 的明确子项，因此单独定义这一套白名单；
// 两套域互不调用，避免「为了卸载方便而放宽清理」。

/// 卸载域硬编码禁止的绝对前缀（`/` 单独判断）。
const FORBIDDEN_UNINSTALL_PREFIXES: &[&str] = &[
    "/System",
    "/Library/Apple",
    "/usr",
    "/bin",
    "/sbin",
    "/dev",
    "/etc",
    "/cores",
    "/Volumes",
    "/private/etc",
    "/private/var/vm",
];

/// 直接位于 `$HOME` 下、但绝不允许整体移走的隐藏目录。
///
/// 它们本身是用户配置/凭据的容器，只能通过更具体的白名单根（如 `~/.config/<name>`）
/// 处理其中的子项；`~/.ssh` 这类则完全不允许作为卸载目标。
const PROTECTED_HOME_DOT_ENTRIES: &[&str] = &[
    ".ssh", ".gnupg", ".aws", ".kube", ".docker", ".config", ".cache", ".local", ".Trash",
];

/// 连子项也不允许作为卸载目标的隐藏目录（凭据与废纸篓）。
const PROTECTED_HOME_SUBTREES: &[&str] = &[".ssh", ".gnupg", ".aws", ".kube", ".docker", ".Trash"];

/// 卸载安全域的失败原因。
#[derive(Debug, Clone, PartialEq, Eq, thiserror::Error)]
pub enum UninstallScopeError {
    /// 路径不是绝对路径。
    #[error("卸载目标必须是绝对路径：{0}")]
    RelativePath(PathBuf),
    /// 目标就是 `$HOME` 本身。
    #[error("不允许把 $HOME 本身作为卸载目标：{0}")]
    HomeItself(PathBuf),
    /// 落在硬编码禁止区域。
    #[error("路径位于卸载禁止区域：{0}")]
    Forbidden(PathBuf),
    /// Rinse 自身、自身数据目录，或受保护的隐藏凭据目录。
    #[error("路径属于受保护对象：{0}")]
    Protected(PathBuf),
    /// 等于某个白名单根目录本身。
    #[error("不允许删除白名单根目录本身：{0}")]
    RootItself(PathBuf),
    /// 不在任何卸载白名单根之下。
    #[error("路径不在卸载白名单内：{0}")]
    OutsideAllowedRoot(PathBuf),
}

/// 校验一个卸载目标，返回纯词法归一化后的路径。
///
/// 规则：
/// 1. 纯词法归一化，不跟随符号链接；
/// 2. 先拦 `/`、`/System`、`/usr` 等硬红线与 Rinse 自身/自身数据目录；
/// 3. 仅放行白名单根之下的**严格子项**，或不在 `/System` 下的第三方 `.app`；
/// 4. 白名单根本身一律拒绝（包括 `~/Library/Application Support`、`/Library/LaunchDaemons`）。
pub fn ensure_uninstall_target(
    home: &Path,
    path: &Path,
    self_bundle_path: Option<&Path>,
) -> Result<PathBuf, UninstallScopeError> {
    if !path.is_absolute() {
        return Err(UninstallScopeError::RelativePath(path.to_path_buf()));
    }

    let home = normalize_lexical(home);
    if !is_sane_home(&home) {
        return Err(UninstallScopeError::Forbidden(home));
    }
    let normalized = normalize_lexical(path);

    if normalized == Path::new("/") || is_forbidden_uninstall_prefix(&normalized) {
        return Err(UninstallScopeError::Forbidden(normalized));
    }
    if normalized == home {
        return Err(UninstallScopeError::HomeItself(normalized));
    }

    let rinse_data = home.join("Library/Application Support/Rinse");
    if is_same_or_descendant(&normalized, &rinse_data) {
        return Err(UninstallScopeError::Protected(normalized));
    }
    if let Some(self_bundle) = self_bundle_path {
        let self_bundle = normalize_lexical(self_bundle);
        if is_same_or_descendant(&normalized, &self_bundle) {
            return Err(UninstallScopeError::Protected(normalized));
        }
    }

    if PROTECTED_HOME_SUBTREES
        .iter()
        .any(|entry| is_same_or_descendant(&normalized, &home.join(entry)))
    {
        return Err(UninstallScopeError::Protected(normalized));
    }

    let roots = uninstall_roots(&home);
    if roots.contains(&normalized) {
        return Err(UninstallScopeError::RootItself(normalized));
    }

    // 第三方 `.app` 本体可以整体移走；`/System` 等已在上面拦掉。
    if normalized.extension().is_some_and(|ext| ext == "app") {
        return Ok(normalized);
    }

    if roots
        .iter()
        .any(|root| is_strict_descendant(&normalized, root))
    {
        return Ok(normalized);
    }

    if is_home_dot_target(&home, &normalized) {
        return Ok(normalized);
    }

    if is_var_temp_cache(&normalized) {
        return Ok(normalized);
    }

    Err(UninstallScopeError::OutsideAllowedRoot(normalized))
}

/// 全部卸载白名单根：用户域 + 系统域。
fn uninstall_roots(home: &Path) -> Vec<PathBuf> {
    let mut roots = vec![
        home.join("Library/Application Support"),
        home.join("Library/Caches"),
        home.join("Library/Preferences"),
        home.join("Library/Preferences/ByHost"),
        home.join("Library/Containers"),
        home.join("Library/Group Containers"),
        home.join("Library/Saved Application State"),
        home.join("Library/Logs"),
        home.join("Library/LaunchAgents"),
        home.join("Library/HTTPStorages"),
        home.join("Library/WebKit"),
        home.join("Library/Application Scripts"),
        home.join("Library/Cookies"),
        home.join("Library/SyncedPreferences"),
        home.join("Library/PreferencePanes"),
        home.join("Library/Services"),
        home.join("Library/QuickLook"),
        home.join(".config"),
        home.join(".cache"),
        home.join(".local/share"),
    ];
    for root in [
        "/Library/Application Support",
        "/Library/Caches",
        "/Library/Preferences",
        "/Library/LaunchAgents",
        "/Library/LaunchDaemons",
        "/Library/PrivilegedHelperTools",
        "/Library/Logs",
        "/Library/PreferencePanes",
        "/Library/SystemExtensions",
        "/Users/Shared",
        "/private/var/db/receipts",
    ] {
        roots.push(PathBuf::from(root));
    }
    roots
}

/// 是否落在硬编码禁止前缀内。
fn is_forbidden_uninstall_prefix(path: &Path) -> bool {
    FORBIDDEN_UNINSTALL_PREFIXES
        .iter()
        .any(|prefix| path.starts_with(prefix))
}

/// 路径等于 `root` 或位于其下。
fn is_same_or_descendant(path: &Path, root: &Path) -> bool {
    path == root || path.starts_with(root)
}

/// 路径是 `root` 的严格子项（不等于根）。
fn is_strict_descendant(path: &Path, root: &Path) -> bool {
    path != root && path.starts_with(root)
}

/// `$HOME` 下直接隐藏项：允许作为卸载目标，但凭据/基础容器除外。
fn is_home_dot_target(home: &Path, path: &Path) -> bool {
    if path.parent() != Some(home) {
        return false;
    }
    let Some(name) = path.file_name().and_then(|name| name.to_str()) else {
        return false;
    };
    name.starts_with('.')
        && name != "."
        && name != ".."
        && !PROTECTED_HOME_DOT_ENTRIES.contains(&name)
}

/// `/private/var/folders/<xx>/<yy>/C/<bundle>` 的严格子项。
fn is_var_temp_cache(path: &Path) -> bool {
    let Some(rest) = path.strip_prefix("/private/var/folders").ok() else {
        return false;
    };
    let mut components = rest.components();
    let Some(bucket) = components.next() else {
        return false;
    };
    let Some(hash) = components.next() else {
        return false;
    };
    let Some(cache) = components.next() else {
        return false;
    };
    let Some(child) = components.next() else {
        return false;
    };
    !bucket.as_os_str().is_empty()
        && !hash.as_os_str().is_empty()
        && cache.as_os_str() == "C"
        && !child.as_os_str().is_empty()
}
