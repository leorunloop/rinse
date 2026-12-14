//! 待处理计划的原子磁盘存储与守护进程实例锁。

use std::fs::{self, File, OpenOptions};
use std::io::{self, Write};
use std::os::fd::AsRawFd;
use std::path::{Path, PathBuf};

use rinse_core::{PendingPlanError, PendingPlanSnapshot, PendingPlanStore};

/// 待处理计划文件名。
pub const PENDING_PLAN_FILE_NAME: &str = "pending_plan.json";
/// 守护进程实例锁文件名。
pub const RUN_LOCK_FILE_NAME: &str = "rinsed.lock";

/// 原生待处理计划存储。
#[derive(Debug, Default, Clone, Copy)]
pub struct FilePendingPlanStore;

impl FilePendingPlanStore {
    /// 正式文件路径。
    #[must_use]
    pub fn plan_path(home: &Path) -> PathBuf {
        home.join("Library/Application Support/Rinse")
            .join(PENDING_PLAN_FILE_NAME)
    }

    fn temp_path(home: &Path) -> PathBuf {
        home.join("Library/Application Support/Rinse")
            .join("pending_plan.json.tmp")
    }
}

impl PendingPlanStore for FilePendingPlanStore {
    fn load(&self, home: &Path) -> Result<Option<PendingPlanSnapshot>, PendingPlanError> {
        let bytes = match fs::read(Self::plan_path(home)) {
            Ok(bytes) => bytes,
            Err(err) if err.kind() == io::ErrorKind::NotFound => return Ok(None),
            Err(err) => return Err(PendingPlanError::Io(err.to_string())),
        };
        serde_json::from_slice(&bytes)
            .map(Some)
            .map_err(|err| PendingPlanError::Corrupted(err.to_string()))
    }

    fn save(&self, home: &Path, snapshot: &PendingPlanSnapshot) -> Result<(), PendingPlanError> {
        let path = Self::plan_path(home);
        let parent = path
            .parent()
            .ok_or_else(|| PendingPlanError::Io("待处理计划目录不可用".to_owned()))?;
        fs::create_dir_all(parent).map_err(|err| PendingPlanError::Io(err.to_string()))?;
        let json = serde_json::to_vec_pretty(snapshot)
            .map_err(|err| PendingPlanError::Io(err.to_string()))?;
        let temp = Self::temp_path(home);
        let mut file = OpenOptions::new()
            .create(true)
            .truncate(true)
            .write(true)
            .open(&temp)
            .map_err(|err| PendingPlanError::Io(err.to_string()))?;
        file.write_all(&json)
            .and_then(|()| file.sync_all())
            .map_err(|err| PendingPlanError::Io(err.to_string()))?;
        drop(file);
        fs::rename(&temp, &path).map_err(|err| PendingPlanError::Io(err.to_string()))?;
        if let Ok(dir) = File::open(parent) {
            let _ = dir.sync_all();
        }
        Ok(())
    }
}

/// 非阻塞的守护进程运行锁；随 `File` 释放自动解锁。
#[derive(Debug)]
pub struct RinsedRunLock {
    _file: File,
}

impl RinsedRunLock {
    /// 尝试获取 `Application Support/Rinse/rinsed.lock` 的独占锁。
    ///
    /// # Errors
    ///
    /// 锁文件无法创建或 `flock` 返回非 `EWOULDBLOCK` 错误时返回 [`PendingPlanError::Io`]。
    pub fn try_acquire(home: &Path) -> Result<Option<Self>, PendingPlanError> {
        let dir = home.join("Library/Application Support/Rinse");
        fs::create_dir_all(&dir).map_err(|err| PendingPlanError::Io(err.to_string()))?;
        let file = OpenOptions::new()
            .create(true)
            .write(true)
            .truncate(false)
            .open(dir.join(RUN_LOCK_FILE_NAME))
            .map_err(|err| PendingPlanError::Io(err.to_string()))?;
        // SAFETY: `file` 持有有效文件描述符，`flock` 不访问其他内存。
        let result = unsafe { libc::flock(file.as_raw_fd(), libc::LOCK_EX | libc::LOCK_NB) };
        if result == 0 {
            return Ok(Some(Self { _file: file }));
        }
        let err = io::Error::last_os_error();
        if err.raw_os_error() == Some(libc::EWOULDBLOCK) {
            return Ok(None);
        }
        Err(PendingPlanError::Io(err.to_string()))
    }
}

#[cfg(test)]
mod tests {
    use rinse_core::{PendingPlanSnapshot, PendingPlanStore};
    use rinse_testkit::FixtureHome;

    use super::{FilePendingPlanStore, RinsedRunLock};

    #[test]
    fn missing_plan_is_none() {
        let home = FixtureHome::empty();
        assert_eq!(FilePendingPlanStore.load(home.path()).expect("load"), None);
    }

    #[test]
    fn round_trips_plan() {
        let home = FixtureHome::empty();
        let snapshot = PendingPlanSnapshot {
            run_at_unix: 42,
            reclaimable_bytes: 99,
            item_count: 2,
            ..PendingPlanSnapshot::default()
        };
        FilePendingPlanStore
            .save(home.path(), &snapshot)
            .expect("save");
        assert_eq!(
            FilePendingPlanStore.load(home.path()).expect("load"),
            Some(snapshot)
        );
    }

    #[test]
    fn corrupted_plan_is_reported() {
        let home = FixtureHome::empty();
        let path = FilePendingPlanStore::plan_path(home.path());
        std::fs::create_dir_all(path.parent().expect("parent")).expect("dir");
        std::fs::write(path, b"{broken").expect("write");
        assert!(matches!(
            FilePendingPlanStore.load(home.path()),
            Err(rinse_core::PendingPlanError::Corrupted(_))
        ));
    }

    #[test]
    fn lock_is_nonblocking_and_released_on_drop() {
        let home = FixtureHome::empty();
        let first = RinsedRunLock::try_acquire(home.path())
            .expect("lock")
            .expect("first");
        assert!(
            RinsedRunLock::try_acquire(home.path())
                .expect("second")
                .is_none()
        );
        drop(first);
        assert!(
            RinsedRunLock::try_acquire(home.path())
                .expect("third")
                .is_some()
        );
    }
}
