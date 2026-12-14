//! 端到端：真实空间会话 → 查重 → 全选清理时的“至少保留一份”护栏。

#![expect(
    clippy::expect_used,
    reason = "集成测试的前提无法建立时直接失败，避免把错误吞成跳过"
)]

use std::path::{Path, PathBuf};
use std::sync::Mutex;
use std::thread;
use std::time::{Duration, Instant};

use rinse_core::executor::FixedClock;
use rinse_core::space::{SpaceEntryDto, SpaceScanScope, SpaceScanStatus};
use rinse_core::{JournalRecord, JournalStore, PathUsageProbe, TrashMover};
use rinse_engine::{
    apply_space_nodes_with, free_space_session, poll_space_duplicates, poll_space_scan,
    start_space_duplicates, start_space_scan,
};

struct RecordingMover {
    paths: Mutex<Vec<PathBuf>>,
}

impl RecordingMover {
    fn new() -> Self {
        Self {
            paths: Mutex::new(Vec::new()),
        }
    }
}

impl TrashMover for RecordingMover {
    fn move_to_trash(&self, path: &Path) -> Result<PathBuf, String> {
        self.paths
            .lock()
            .expect("记录路径")
            .push(path.to_path_buf());
        Ok(PathBuf::from("/tmp/rinse-trash").join(path.file_name().unwrap_or_default()))
    }

    fn restore_from_trash(&self, _trashed: &Path, _original: &Path) -> Result<(), String> {
        Ok(())
    }
}

struct MemoryJournal;

impl JournalStore for MemoryJournal {
    fn write_batch(&self, home: &Path, _record: &JournalRecord) -> Result<PathBuf, String> {
        Ok(home.join("journal.json"))
    }

    fn read_batch(&self, _home: &Path, _batch_id: &str) -> Result<JournalRecord, String> {
        Err("测试不读取 journal".to_owned())
    }
}

struct NoProcesses;

impl PathUsageProbe for NoProcesses {
    fn processes_using(&self, _path: &Path) -> Result<Vec<String>, String> {
        Ok(Vec::new())
    }
}

fn wait_scan(session_id: &str) {
    let deadline = Instant::now() + Duration::from_secs(10);
    loop {
        let snapshot = poll_space_scan(session_id).expect("轮询扫描");
        if matches!(
            snapshot.status,
            SpaceScanStatus::Completed | SpaceScanStatus::Failed | SpaceScanStatus::Cancelled
        ) {
            assert_eq!(
                snapshot.status,
                SpaceScanStatus::Completed,
                "{:?}",
                snapshot.error
            );
            return;
        }
        assert!(Instant::now() < deadline, "扫描超时");
        thread::sleep(Duration::from_millis(20));
    }
}

fn wait_duplicates(session_id: &str) -> rinse_core::space::SpaceDuplicateSnapshot {
    let deadline = Instant::now() + Duration::from_secs(10);
    loop {
        let snapshot = poll_space_duplicates(session_id).expect("轮询查重");
        if matches!(
            snapshot.status,
            rinse_core::space::SpaceDuplicateStatus::Completed
                | rinse_core::space::SpaceDuplicateStatus::Failed
                | rinse_core::space::SpaceDuplicateStatus::Cancelled
        ) {
            assert_eq!(
                snapshot.status,
                rinse_core::space::SpaceDuplicateStatus::Completed,
                "{:?}",
                snapshot.error
            );
            return snapshot;
        }
        assert!(Instant::now() < deadline, "查重超时");
        thread::sleep(Duration::from_millis(20));
    }
}

#[test]
fn duplicate_scan_then_apply_keeps_one_copy_and_prunes_page() {
    let home: PathBuf = std::env::var_os("HOME").expect("测试需要 HOME").into();
    let root = home.join(format!(".rinse-duplicates-test-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&root);
    std::fs::create_dir_all(&root).expect("创建测试目录");
    let write = |name: &str| {
        let path = root.join(name);
        std::fs::create_dir_all(path.parent().expect("父目录")).expect("创建父目录");
        std::fs::write(&path, vec![b'x'; 64 * 1024]).expect("写文件");
        path
    };
    write("a.bin");
    write("b.bin");
    write("c.bin");
    let session =
        start_space_scan(SpaceScanScope::CustomPath { path: root.clone() }).expect("启动空间扫描");
    wait_scan(&session.session_id);
    let duplicates = start_space_duplicates(&session.session_id, 1).expect("启动查重");
    assert_eq!(
        duplicates.status,
        rinse_core::space::SpaceDuplicateStatus::Scanning
    );
    let snapshot = wait_duplicates(&session.session_id);
    let page = snapshot.page.expect("查重页面");
    assert_eq!(page.total_groups, 1);
    let group = &page.groups[0];
    assert_eq!(group.entries.len(), 3);

    let ids = group
        .entries
        .iter()
        .map(|entry: &SpaceEntryDto| entry.id)
        .collect::<Vec<_>>();
    let mover = RecordingMover::new();
    let report = apply_space_nodes_with(
        &session.session_id,
        &ids,
        &mover,
        &MemoryJournal,
        &NoProcesses,
        &FixedClock(1),
    )
    .expect("执行空间清理");
    assert_eq!(report.apply.trashed_count, 2);
    assert_eq!(report.apply.skipped_count, 1);
    assert_eq!(report.pruned_count, 2);
    assert_eq!(mover.paths.lock().expect("读取路径").len(), 2);

    let after = poll_space_duplicates(&session.session_id).expect("刷新查重页面");
    assert_eq!(after.page.expect("页面").total_groups, 0);
    free_space_session(&session.session_id).expect("释放会话");
    let _ = std::fs::remove_dir_all(&root);
}
