//! 测试夹具：在临时目录里搭一个假的 `$HOME`。
//!
//! 只给本 workspace 的测试用（各 crate 把它列为 dev-dependency）。所有被测代码都以
//! 「扫描根」为参数，所以测试可以完全不碰真实用户目录。

#![forbid(unsafe_code)]
#![expect(
    clippy::expect_used,
    reason = "夹具搭不起来时测试没有继续的意义：直接 panic，并说明卡在哪一步"
)]

use std::fs;
use std::path::{Path, PathBuf};

use tempfile::TempDir;

const KIB: usize = 1024;
const MIB: usize = 1024 * KIB;

/// 一个临时的假 `$HOME`；值被丢弃时整个目录一并删除。
#[derive(Debug)]
pub struct FixtureHome {
    dir: TempDir,
}

impl FixtureHome {
    /// 空的 home。
    #[must_use]
    pub fn empty() -> Self {
        Self {
            dir: tempfile::tempdir().expect("创建临时 home"),
        }
    }

    /// 带一份典型垃圾的 home：
    ///
    /// - `Library/Caches/big`：两个 2 MiB 的文件，共 4 MiB；
    /// - `Library/Caches/small`：一个 100 KiB 的文件（低于规划器的 1 MiB 阈值）；
    /// - `Library/Logs/diag`：一个 2 MiB 的日志。
    #[must_use]
    pub fn with_typical_junk() -> Self {
        let home = Self::empty();
        home.write_file("Library/Caches/big/blob-0.bin", 2 * MIB);
        home.write_file("Library/Caches/big/blob-1.bin", 2 * MIB);
        home.write_file("Library/Caches/small/tiny.bin", 100 * KIB);
        home.write_file("Library/Logs/diag/app.log", 2 * MIB);
        home
    }

    /// home 的绝对路径。
    #[must_use]
    pub fn path(&self) -> &Path {
        self.dir.path()
    }

    /// 在 home 下写一个 `len` 字节的文件（自动创建父目录），返回它的绝对路径。
    pub fn write_file(&self, relative: &str, len: usize) -> PathBuf {
        let path = self.path().join(relative);
        write_bytes(&path, len);
        path
    }

    /// 在 home 下创建一个目录（含所有父目录），返回它的绝对路径。
    pub fn create_dir(&self, relative: &str) -> PathBuf {
        let path = self.path().join(relative);
        fs::create_dir_all(&path).expect("创建目录");
        path
    }
}

/// 写一个 `len` 字节的文件，自动创建父目录。
pub fn write_bytes(path: &Path, len: usize) {
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent).expect("创建父目录");
    }
    fs::write(path, vec![b'x'; len]).expect("写文件");
}
