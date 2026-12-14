//! 空间扫描后台线程与只读快照。

use std::sync::atomic::AtomicBool;
use std::sync::{Arc, Mutex};

use rinse_core::space::{
    SpaceScanProgress, SpaceScanScope, SpaceScanSnapshot, SpaceScanStatus, SpaceTree,
};
use rinse_macos::SpaceScanOutput;

use super::{SessionState, lock_state};

pub(super) fn run_scan(
    scope: SpaceScanScope,
    _id: String,
    cancel: Arc<AtomicBool>,
    state: Arc<Mutex<SessionState>>,
) {
    let home = crate::current_home();
    let mut progress = |progress: SpaceScanProgress| {
        if let Ok(mut state) = state.lock()
            && state.status == SpaceScanStatus::Scanning
        {
            state.progress = progress;
        }
    };
    match rinse_macos::scan_space(&scope, &home, &cancel, &mut progress) {
        Ok(output) => finish_ok(&state, output),
        Err(error) => {
            let mut state = lock_state(&state);
            state.status = SpaceScanStatus::Failed;
            state.error = Some(error.to_string());
        }
    }
}

fn finish_ok(state: &Arc<Mutex<SessionState>>, output: SpaceScanOutput) {
    let mut state = lock_state(state);
    state.status = if output.cancelled {
        SpaceScanStatus::Cancelled
    } else {
        SpaceScanStatus::Completed
    };
    state.progress.dirs_scanned = output.dirs_scanned;
    state.progress.files_scanned = output.files_scanned;
    state.progress.bytes_scanned = output.volume.scanned_bytes;
    state.progress.inaccessible_dir_count = output.volume.inaccessible_dir_count;
    state.volume = Some(output.volume);
    state.tree = Some(output.tree);
}

pub(super) fn snapshot(id: &str, state: &SessionState) -> SpaceScanSnapshot {
    SpaceScanSnapshot {
        session_id: id.to_owned(),
        status: state.status,
        progress: state.progress.clone(),
        volume: state.volume.clone(),
        root_id: state.tree.as_ref().map(SpaceTree::root_id),
        total_nodes: state.tree.as_ref().map_or(0, |tree| tree.len() as u64),
        error: state.error.clone(),
    }
}
