//! home 目录解析。
//!
//! 所有目标路径都由 `home()` 推导，测试与演示可用 `RINSE_HOME` 覆盖，
//! 因此 CLI 的集成测试可以在 tempdir 里构造 fixture，完全不碰真实用户目录。

use std::path::{Path, PathBuf};

/// 返回当前用户的 home 目录。
///
/// 优先级：`RINSE_HOME` > `$HOME` > `/`。两个环境变量都不存在时回退到 `/`
/// （此时目标表会全部落在禁止区域，扫描结果为空而不是误删，属于安全降级）。
#[must_use]
pub fn home() -> PathBuf {
    for key in ["RINSE_HOME", "HOME"] {
        if let Some(value) = std::env::var_os(key)
            && !value.is_empty()
        {
            return PathBuf::from(value);
        }
    }
    PathBuf::from("/")
}

/// 拼出 `home/Library/<sub>`。
///
/// `sub` 允许含 `/`（例如 `Developer/Xcode/DerivedData`），避免每个目标都手写 `join` 链。
#[must_use]
pub fn library_subpath(home: &Path, sub: &str) -> PathBuf {
    home.join("Library").join(sub)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn library_subpath_is_under_home() {
        let home = Path::new("/Users/example");
        assert_eq!(
            library_subpath(home, "Caches"),
            Path::new("/Users/example/Library/Caches")
        );
        assert_eq!(
            library_subpath(home, "Developer/Xcode/DerivedData"),
            Path::new("/Users/example/Library/Developer/Xcode/DerivedData")
        );
    }
}
