use std::path::{Path, PathBuf};
use std::sync::atomic::AtomicBool;
use std::sync::{Arc, Mutex};

use rinse_core::executor::Clock;
use rinse_core::space::{
    SpaceNodeKind, SpaceScanProgress, SpaceScanStatus, SpaceTagFlags, SpaceTree, SpaceVolumeSummary,
};
use rinse_core::{JournalRecord, JournalStore, PathUsageProbe, TrashMover};

use super::{
    ActiveSpaceSession, DuplicateState, SessionState, apply_space_nodes_with, lock_session,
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
            .expect("记录废纸篓路径")
            .push(path.to_path_buf());
        Ok(PathBuf::from("/tmp/trash").join(path.file_name().unwrap_or_default()))
    }

    fn restore_from_trash(
        &self,
        _trashed_path: &Path,
        _original_path: &Path,
    ) -> Result<(), String> {
        Ok(())
    }
}

struct FakeJournal;

impl JournalStore for FakeJournal {
    fn write_batch(&self, home: &Path, _record: &JournalRecord) -> Result<PathBuf, String> {
        Ok(home.join("journal.json"))
    }

    fn read_batch(&self, home: &Path, _batch_id: &str) -> Result<JournalRecord, String> {
        Err(format!("测试不读取 journal：{}", home.display()))
    }
}

struct EmptyProbe;

impl PathUsageProbe for EmptyProbe {
    fn processes_using(&self, _path: &Path) -> Result<Vec<String>, String> {
        Ok(Vec::new())
    }
}

struct FixedTestClock;

impl Clock for FixedTestClock {
    fn now_unix(&self) -> u64 {
        42
    }
}

fn volume(scanned: u64) -> SpaceVolumeSummary {
    SpaceVolumeSummary {
        total_bytes: 10_000,
        scanned_bytes: scanned,
        purgeable_bytes: 0,
        available_bytes: 5_000,
        unscanned_or_protected_bytes: 1_000,
        inaccessible_dir_count: 0,
    }
}

#[test]
fn apply_hard_rejects_protected_and_dataless_then_prunes_and_updates_volume() {
    let root = std::env::current_dir().expect("读取工作目录");
    let file_path = root.join("Cargo.toml");

    let mut tree = SpaceTree::new(root.clone(), root.clone());
    let file = tree
        .insert_child(
            0,
            "Cargo.toml",
            SpaceNodeKind::File,
            100,
            10,
            0,
            SpaceTagFlags::empty(),
        )
        .expect("插入文件");
    let protected = tree
        .insert_child(
            0,
            "Library",
            SpaceNodeKind::Dir,
            50,
            0,
            0,
            SpaceTagFlags::PROTECTED,
        )
        .expect("插入受保护节点");
    let dataless = tree
        .insert_child(
            0,
            "Cloud",
            SpaceNodeKind::File,
            30,
            0,
            0,
            SpaceTagFlags::DATALESS,
        )
        .expect("插入云端占位");
    let state = Arc::new(Mutex::new(SessionState {
        status: SpaceScanStatus::Completed,
        progress: SpaceScanProgress::default(),
        volume: Some(volume(180)),
        tree: Some(tree),
        error: None,
        duplicates: DuplicateState::new(),
    }));
    *lock_session() = Some(ActiveSpaceSession {
        id: "space-apply-test".to_owned(),
        cancel: Arc::new(AtomicBool::new(false)),
        state,
        handle: None,
        duplicates: None,
    });

    let mover = RecordingMover::new();
    let report = apply_space_nodes_with(
        "space-apply-test",
        &[file, protected, dataless],
        &mover,
        &FakeJournal,
        &EmptyProbe,
        &FixedTestClock,
    )
    .expect("执行空间清理");

    assert_eq!(report.apply.trashed_count, 1);
    assert_eq!(report.apply.skipped_count, 2);
    assert_eq!(report.pruned_count, 1);
    assert_eq!(report.volume.expect("卷摘要").scanned_bytes, 80);
    assert_eq!(
        mover.paths.lock().expect("读取移动记录").as_slice(),
        [file_path]
    );
    assert!(lock_session().take().is_some());
}
