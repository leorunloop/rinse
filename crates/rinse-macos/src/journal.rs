//! 批次 journal 的磁盘实现：`$HOME/Library/Application Support/Rinse/journals/<batch_id>.json`。
//!
//! 崩溃安全靠两点，缺一不可：
//! 1. **写临时文件 → `sync_all()` → 原子 rename 到最终名**：任何时刻被 kill，
//!    读者看到的要么是旧文件，要么是新文件，不会是半截 JSON；
//! 2. rename 之后再 `fsync` 一次目录：让「新名字」这条目录项本身也落盘。
//!
//! journal 是执行器的**唯一事实来源**：它先于任何文件操作落盘，回滚完全依赖它。

use std::fs::{self, File, OpenOptions};
use std::io::Write;
use std::path::{Path, PathBuf};

use rinse_core::{JournalRecord, JournalStore};

/// journal 相对 `home` 的目录。
const JOURNAL_DIR: &str = "Library/Application Support/Rinse/journals";

/// 真实实现：JSON 文件落盘。
#[derive(Debug, Clone, Copy, Default)]
pub struct FileJournalStore;

impl JournalStore for FileJournalStore {
    fn write_batch(&self, home: &Path, record: &JournalRecord) -> Result<PathBuf, String> {
        let dir = journal_dir(home)?;
        fs::create_dir_all(&dir)
            .map_err(|err| format!("无法创建 journal 目录 {}：{err}", dir.display()))?;

        let final_path = dir.join(format!("{}.json", record.batch_id));
        let body = serde_json::to_vec_pretty(record)
            .map_err(|err| format!("journal 序列化失败：{err}"))?;

        // 临时文件与最终文件同目录：rename 才是原子的（跨卷会退化成复制）。
        let temp_path = dir.join(format!(".{}.json.tmp", record.batch_id));
        write_and_sync(&temp_path, &body)?;
        // rename 失败时**不清理**临时文件：这里是唯一允许写盘的地方，而永久删除 API
        // 在那个白名单里也是禁止的（见 check-standards.sh）。临时文件名由批次 id 决定，
        // 同一个批次再写一次就会覆盖它；它只是个隐藏的 `.` 前缀文件，留在我们自己的目录里。
        fs::rename(&temp_path, &final_path)
            .map_err(|err| format!("无法提交 journal {}：{err}", final_path.display()))?;

        // 目录项本身也要落盘，否则崩溃后可能看到旧目录内容。
        sync_dir(&dir)?;
        Ok(final_path)
    }

    fn read_batch(&self, home: &Path, batch_id: &str) -> Result<JournalRecord, String> {
        let dir = journal_dir(home)?;
        let path = dir.join(format!("{batch_id}.json"));
        let raw =
            fs::read(&path).map_err(|err| format!("无法读取 journal {}：{err}", path.display()))?;
        serde_json::from_slice(&raw)
            .map_err(|err| format!("journal 内容非法 {}：{err}", path.display()))
    }
}

/// journal 目录的绝对路径，并校验它仍在 `$HOME` 内。
fn journal_dir(home: &Path) -> Result<PathBuf, String> {
    let normalized = rinse_core::scope::normalize_lexical(home);
    if !rinse_core::scope::is_sane_home(&normalized) {
        return Err(format!(
            "允许域根不健全，拒绝写 journal：{}",
            home.display()
        ));
    }
    let dir = normalized.join(JOURNAL_DIR);
    // 目录本身是我们拼出来的，但 `home` 可能是用户传进来的怪路径，仍复核一次。
    if !rinse_core::scope::is_under_home(&normalized, &dir) || dir == normalized {
        return Err(format!("journal 目录越出允许域：{}", dir.display()));
    }
    Ok(dir)
}

/// 写文件并 `fsync`。
fn write_and_sync(path: &Path, body: &[u8]) -> Result<(), String> {
    let mut file = OpenOptions::new()
        .write(true)
        .create(true)
        .truncate(true)
        .open(path)
        .map_err(|err| format!("无法创建 journal 临时文件 {}：{err}", path.display()))?;
    file.write_all(body)
        .map_err(|err| format!("无法写入 journal {}：{err}", path.display()))?;
    // `sync_all` = fsync：数据与元数据都落到稳定存储之后才返回。
    file.sync_all()
        .map_err(|err| format!("无法 fsync journal {}：{err}", path.display()))?;
    Ok(())
}

/// 对目录做一次 `fsync`，让其中新建/改名的目录项落盘。
fn sync_dir(dir: &Path) -> Result<(), String> {
    match File::open(dir) {
        Ok(handle) => handle
            .sync_all()
            .map_err(|err| format!("无法 fsync journal 目录 {}：{err}", dir.display())),
        // 某些文件系统不支持对目录 fsync；此时前面的文件 fsync 已经提供了主要保障。
        Err(_) => Ok(()),
    }
}
