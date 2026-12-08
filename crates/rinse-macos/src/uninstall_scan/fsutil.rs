//! 卸载/孤立扫描共用的只读文件系统小工具。

use std::path::Path;

use rinse_core::{WalkOptions, Walker};

use crate::FastWalker;

/// 是否是符号链接（不跟随）。
pub(crate) fn is_symlink(path: &Path) -> bool {
    std::fs::symlink_metadata(path)
        .ok()
        .is_some_and(|meta| meta.file_type().is_symlink())
}

/// 父目录对当前用户是否可写；不可写时该条需要一次管理员授权。
pub(crate) fn parent_is_writable(path: &Path) -> bool {
    use std::os::unix::ffi::OsStrExt;

    let Some(parent) = path.parent() else {
        return false;
    };
    let Ok(c_parent) = std::ffi::CString::new(parent.as_os_str().as_bytes()) else {
        return false;
    };
    // SAFETY: `c_parent` 是以 NUL 结尾的合法 C 字符串，`access` 只读检查权限。
    unsafe { libc::access(c_parent.as_ptr(), libc::W_OK) == 0 }
}

/// 计算路径字节数；第二个返回值表示「遇到了读不到的内容」。
pub(crate) fn path_bytes(path: &Path) -> (u64, bool) {
    let Ok(meta) = std::fs::symlink_metadata(path) else {
        return (0, true);
    };
    if meta.is_dir() {
        match FastWalker.walk(path, &WalkOptions::default()) {
            Ok(summary) => (summary.bytes, summary.unreadable_dirs > 0),
            Err(_) => (0, true),
        }
    } else {
        (meta.len(), false)
    }
}
