//! 平台无关的写路径能力：废纸篓与 journal 存储。
//!
//! `rinse-core` 不碰真实文件系统，也不链接任何 macOS API：这两个 trait 就是写路径
//! 在 core 侧的边界。真实实现在 `rinse-macos`，单元测试里用内存假实现，
//! 因此安全状态机可以在任何平台上被完整测到。

use std::path::{Path, PathBuf};

use crate::apply::JournalRecord;

/// 把文件移入系统废纸篓，并把文件放回原位。
///
/// 实现必须是「移到废纸篓」语义，不允许永久删除：用户能从 Finder 里找回来，
/// 这是整个清理功能可被信任的前提。
pub trait TrashMover {
    /// 把 `path` 移入废纸篓，返回它实际落入的路径。
    ///
    /// 失败原因用字符串返回：调用方只把它写进结果与 journal，不做分支判断。
    fn move_to_trash(&self, path: &Path) -> Result<PathBuf, String>;

    /// 把 `trashed_path` 放回 `original_path`。
    ///
    /// 调用方已经保证 `original_path` 当前不存在，实现不应再覆盖它。
    fn restore_from_trash(&self, trashed_path: &Path, original_path: &Path) -> Result<(), String>;
}

/// 查询某个路径当前是否正被进程使用。
///
/// 为什么这条是安全必需而不是锦上添花：文件「可重建」与「此刻能安全移走」是两件事。
/// 浏览器正在写自己的缓存目录时把它移进废纸篓，轻则移出失败，重则让应用当场出错。
/// 内核在这里只回答「有没有人正在用它」，不判断该不该拦——那个判断在执行器里。
pub trait PathUsageProbe {
    /// 返回正在使用 `path` 的进程名（可能多个）。
    ///
    /// 空 `Vec` 表示没有进程占用，可以安全移出。实现应当**宁可多报**：
    /// 查不清时返回一个占位说明，也比漏报导致移走正在写的文件要好。
    fn processes_using(&self, path: &Path) -> Result<Vec<String>, String>;

    /// 拍一份批次快照：之后对同一批内任意路径的查询都落在内存里。
    ///
    /// 为什么需要它：逐条查询意味着「每个待清理项都遍历全机进程与 fd」。
    /// 清理 90 项就是 90 次全机扫描，在几百个进程 × 每个几十个 fd 的量级上
    /// 是实打实的性能炸弹。拍一次快照后，90 次查询都是纯内存比对。
    ///
    /// 默认实现返回 `None`：表示「该实现没有快照能力，退回逐条查询」。
    /// 既有内存假实现因此零改动。
    fn snapshot(&self) -> Result<Option<Box<dyn PathUsageProbe + '_>>, String> {
        Ok(None)
    }
}

/// 批次 journal 的持久化。
///
/// 契约里最关键的一条：`write_batch` 返回成功，代表内容**已经落到稳定存储**
/// （`fsync` 过）。执行器只有在它返回成功之后才允许动第一个文件。
pub trait JournalStore {
    /// 写入（或覆盖）一个批次记录，返回 journal 文件路径。
    fn write_batch(&self, home: &Path, record: &JournalRecord) -> Result<PathBuf, String>;

    /// 读回一个批次记录。`batch_id` 已由调用方校验过字符集。
    fn read_batch(&self, home: &Path, batch_id: &str) -> Result<JournalRecord, String>;
}
