//! 重复文件查重会话编排：采集树候选、后台三级漏斗、轮询与取消。

use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::thread;

use rinse_core::is_path_excluded;
use rinse_core::space::{
    SpaceDuplicateProgress, SpaceDuplicateSnapshot, SpaceDuplicateStatus, build_duplicate_page,
};

use crate::error::EngineError;

use super::{
    ActiveSpaceSession, DuplicateRuntime, DuplicateState, SessionState, lock_session, lock_state,
};

/// 启动重复文件查重；复用当前会话树，不重新遍历目录。
///
/// # Errors
///
/// 会话不存在、主扫描尚未完成或后台线程无法启动时返回错误。
pub fn start_space_duplicates(
    session_id: &str,
    min_bytes: u64,
) -> Result<SpaceDuplicateSnapshot, EngineError> {
    let min_bytes = if min_bytes == 0 { 1_000_000 } else { min_bytes };
    let previous = {
        let mut slot = lock_session();
        let session = slot
            .as_mut()
            .filter(|session| session.id == session_id)
            .ok_or_else(|| EngineError::Space("空间扫描会话不存在或已释放".to_owned()))?;
        session.duplicates.take()
    };
    if let Some(mut previous) = previous {
        previous.cancel.store(true, Ordering::Relaxed);
        if let Some(handle) = previous.handle.take() {
            let _ = handle.join();
        }
    }
    let mut slot = lock_session();
    let session = slot
        .as_mut()
        .filter(|session| session.id == session_id)
        .ok_or_else(|| EngineError::Space("空间扫描会话不存在或已释放".to_owned()))?;
    let state = Arc::clone(&session.state);
    let cancel = Arc::new(AtomicBool::new(false));
    let (home, mut candidates) = {
        let state = lock_state(&state);
        let tree = state
            .tree
            .as_ref()
            .ok_or_else(|| EngineError::Space("扫描尚未完成，暂不能查重".to_owned()))?;
        (
            tree.home().to_path_buf(),
            tree.collect_duplicate_candidates(min_bytes),
        )
    };
    let excluded_paths = crate::config::load_config(&home)?.excluded_paths;
    candidates.retain(|candidate| !is_path_excluded(&candidate.path, &excluded_paths));
    {
        let mut state = lock_state(&state);
        state.duplicates = DuplicateState {
            status: SpaceDuplicateStatus::Scanning,
            progress: SpaceDuplicateProgress {
                candidates_count: u64::try_from(candidates.len()).unwrap_or(u64::MAX),
                ..SpaceDuplicateProgress::default()
            },
            page: None,
            error: None,
        };
    }
    let thread_state = Arc::clone(&state);
    let thread_cancel = Arc::clone(&cancel);
    let handle = thread::Builder::new()
        .name("rinse-space-duplicates".to_owned())
        .spawn(move || run_duplicate_scan(candidates, min_bytes, thread_cancel, thread_state))
        .map_err(|error| EngineError::Space(format!("无法启动查重线程：{error}")))?;
    session.duplicates = Some(DuplicateRuntime {
        cancel,
        handle: Some(handle),
    });
    let state = lock_state(&state);
    Ok(duplicate_snapshot(session_id, &state))
}

/// 轮询重复文件查重结果。
///
/// # Errors
///
/// 会话不存在时返回错误。
pub fn poll_space_duplicates(session_id: &str) -> Result<SpaceDuplicateSnapshot, EngineError> {
    let slot = lock_session();
    let session = find_session(&slot, session_id)?;
    let state = lock_state(&session.state);
    Ok(duplicate_snapshot(session_id, &state))
}

/// 请求取消重复文件查重，立即返回当前快照。
///
/// # Errors
///
/// 会话不存在时返回错误。
pub fn cancel_space_duplicates(session_id: &str) -> Result<SpaceDuplicateSnapshot, EngineError> {
    let slot = lock_session();
    let session = find_session(&slot, session_id)?;
    if let Some(duplicates) = &session.duplicates {
        duplicates.cancel.store(true, Ordering::Relaxed);
    }
    let mut state = lock_state(&session.state);
    if state.duplicates.status == SpaceDuplicateStatus::Scanning {
        state.duplicates.status = SpaceDuplicateStatus::Cancelled;
    }
    Ok(duplicate_snapshot(session_id, &state))
}

fn run_duplicate_scan(
    candidates: Vec<rinse_core::space::SpaceDuplicateCandidate>,
    min_bytes: u64,
    cancel: Arc<AtomicBool>,
    state: Arc<Mutex<SessionState>>,
) {
    let progress_state = Arc::clone(&state);
    let mut report = |progress: SpaceDuplicateProgress| {
        if let Ok(mut state) = progress_state.lock()
            && state.duplicates.status == SpaceDuplicateStatus::Scanning
        {
            state.duplicates.progress = progress;
        }
    };
    let output = rinse_macos::find_space_duplicates(&candidates, &cancel, &mut report);
    let mut state = lock_state(&state);
    if state.duplicates.status == SpaceDuplicateStatus::Cancelled
        || cancel.load(Ordering::Relaxed)
        || output.cancelled
    {
        state.duplicates.status = SpaceDuplicateStatus::Cancelled;
        return;
    }
    let Some(tree) = state.tree.as_ref() else {
        state.duplicates.status = SpaceDuplicateStatus::Failed;
        state.duplicates.error = Some("查重会话已释放".to_owned());
        return;
    };
    state.duplicates.page = Some(build_duplicate_page(tree, min_bytes, &output.groups));
    state.duplicates.status = SpaceDuplicateStatus::Completed;
    state.duplicates.error = None;
}

fn duplicate_snapshot(id: &str, state: &SessionState) -> SpaceDuplicateSnapshot {
    SpaceDuplicateSnapshot {
        session_id: id.to_owned(),
        status: state.duplicates.status,
        progress: state.duplicates.progress.clone(),
        page: state.duplicates.page.clone(),
        error: state.duplicates.error.clone(),
    }
}

pub(super) fn stop_duplicates(session: &mut ActiveSpaceSession) {
    let Some(mut duplicates) = session.duplicates.take() else {
        return;
    };
    duplicates.cancel.store(true, Ordering::Relaxed);
    if let Some(handle) = duplicates.handle.take() {
        let _ = handle.join();
    }
}

fn find_session<'a>(
    slot: &'a Option<ActiveSpaceSession>,
    session_id: &str,
) -> Result<&'a ActiveSpaceSession, EngineError> {
    slot.as_ref()
        .filter(|session| session.id == session_id)
        .ok_or_else(|| EngineError::Space("空间扫描会话不存在或已释放".to_owned()))
}
