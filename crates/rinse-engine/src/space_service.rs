//! 空间透视会话编排：同一时刻只保留一份活跃索引，后台线程扫描，前台轻量轮询。

use std::collections::HashSet;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Mutex, MutexGuard, PoisonError};
use std::thread::{self, JoinHandle};

use rinse_core::executor::{Clock, SystemClock};
use rinse_core::space::{
    SpaceApplyCandidate, SpaceApplyReport, SpaceChildrenPage, SpaceDuplicateProgress,
    SpaceDuplicateStatus, SpacePruneResult, SpaceScanProgress, SpaceScanScope, SpaceScanSnapshot,
    SpaceScanStartResponse, SpaceScanStatus, SpaceSessionFreeResponse, SpaceSlicePage,
    SpaceSliceQuery, SpaceSortBy, SpaceTree, enforce_keep_one_guard,
};
use rinse_core::unix_now;
use rinse_core::{
    ApplyItem, ApplyReport, ApplyRequest, ApplySkipCode, ApplyStatus, CleanAction, JournalStore,
    PathUsageProbe, Risk, TrashMover,
};
use rinse_macos::{FileJournalStore, FileSystemTrashMover, LibprocUsageProbe};

use crate::error::EngineError;

#[path = "space_apply_support.rs"]
mod space_apply_support;
#[path = "space_duplicates_service.rs"]
mod space_duplicates_service;
#[path = "space_exclusion.rs"]
mod space_exclusion;
#[path = "space_scan_runtime.rs"]
mod space_scan_runtime;

use rinse_core::is_path_excluded;
use space_apply_support::{empty_apply_report, recount_apply, skipped_outcome};
use space_exclusion::mark_excluded_entries;
use space_scan_runtime::{run_scan, snapshot};

use space_duplicates_service::stop_duplicates;

pub use space_duplicates_service::{
    cancel_space_duplicates, poll_space_duplicates, start_space_duplicates,
};

static SPACE_SESSION: Mutex<Option<ActiveSpaceSession>> = Mutex::new(None);
static SESSION_COUNTER: AtomicU64 = AtomicU64::new(0);

pub(crate) struct ActiveSpaceSession {
    id: String,
    cancel: Arc<AtomicBool>,
    pub(crate) state: Arc<Mutex<SessionState>>,
    handle: Option<JoinHandle<()>>,
    duplicates: Option<DuplicateRuntime>,
}

struct DuplicateRuntime {
    cancel: Arc<AtomicBool>,
    handle: Option<JoinHandle<()>>,
}

pub(crate) struct SessionState {
    status: SpaceScanStatus,
    progress: SpaceScanProgress,
    pub(crate) volume: Option<rinse_core::space::SpaceVolumeSummary>,
    pub(crate) tree: Option<SpaceTree>,
    error: Option<String>,
    duplicates: DuplicateState,
}

struct DuplicateState {
    status: SpaceDuplicateStatus,
    progress: SpaceDuplicateProgress,
    page: Option<rinse_core::space::SpaceDuplicatePage>,
    error: Option<String>,
}

impl DuplicateState {
    fn new() -> Self {
        Self {
            status: SpaceDuplicateStatus::Idle,
            progress: SpaceDuplicateProgress::default(),
            page: None,
            error: None,
        }
    }
}

impl SessionState {
    fn new() -> Self {
        Self {
            status: SpaceScanStatus::Scanning,
            progress: SpaceScanProgress::default(),
            volume: None,
            tree: None,
            error: None,
            duplicates: DuplicateState::new(),
        }
    }
}

/// 启动一次空间扫描，立即返回会话 ID。
///
/// 新扫描会取消并等待旧会话退出，避免多份百万级索引叠加。
pub fn start_space_scan(scope: SpaceScanScope) -> Result<SpaceScanStartResponse, EngineError> {
    release_existing();
    let id = next_session_id();
    let cancel = Arc::new(AtomicBool::new(false));
    let state = Arc::new(Mutex::new(SessionState::new()));
    let thread_state = Arc::clone(&state);
    let thread_cancel = Arc::clone(&cancel);
    let thread_id = id.clone();
    let handle = thread::Builder::new()
        .name("rinse-space-scan".to_owned())
        .spawn(move || run_scan(scope, thread_id, thread_cancel, thread_state))
        .map_err(|error| EngineError::Space(format!("无法启动空间扫描线程：{error}")))?;
    let mut slot = lock_session();
    *slot = Some(ActiveSpaceSession {
        id: id.clone(),
        cancel,
        state,
        handle: Some(handle),
        duplicates: None,
    });
    Ok(SpaceScanStartResponse {
        session_id: id,
        status: SpaceScanStatus::Scanning,
    })
}

/// 轮询会话进度与完成后的摘要。
pub fn poll_space_scan(session_id: &str) -> Result<SpaceScanSnapshot, EngineError> {
    let slot = lock_session();
    let session = find_session(&slot, session_id)?;
    let state = lock_state(&session.state);
    Ok(snapshot(&session.id, &state))
}

/// 请求取消当前扫描。
pub fn cancel_space_scan(session_id: &str) -> Result<SpaceScanSnapshot, EngineError> {
    let slot = lock_session();
    let session = find_session(&slot, session_id)?;
    session.cancel.store(true, Ordering::Relaxed);
    if let Some(duplicates) = &session.duplicates {
        duplicates.cancel.store(true, Ordering::Relaxed);
    }
    let mut state = lock_state(&session.state);
    if state.status == SpaceScanStatus::Scanning {
        state.status = SpaceScanStatus::Cancelled;
    }
    Ok(snapshot(&session.id, &state))
}

/// 查询当前目录的一层子节点。
pub fn list_space_children(
    session_id: &str,
    node_id: u32,
    sort: SpaceSortBy,
    limit: u32,
) -> Result<SpaceChildrenPage, EngineError> {
    let slot = lock_session();
    let session = find_session(&slot, session_id)?;
    let state = lock_state(&session.state);
    let tree = state
        .tree
        .as_ref()
        .ok_or_else(|| EngineError::Space("扫描尚未完成，暂不能浏览目录".to_owned()))?;
    let mut page = tree
        .list_children(node_id, sort, limit)
        .ok_or_else(|| EngineError::Space(format!("节点 {node_id} 不存在")))?;
    let excluded_paths = crate::config::load_config(tree.home())?.excluded_paths;
    mark_excluded_entries(&mut page.entries, &excluded_paths);
    Ok(page)
}

/// 查询快捷切片。
pub fn query_space_slice(
    session_id: &str,
    query: &SpaceSliceQuery,
) -> Result<SpaceSlicePage, EngineError> {
    let slot = lock_session();
    let session = find_session(&slot, session_id)?;
    let state = lock_state(&session.state);
    let tree = state
        .tree
        .as_ref()
        .ok_or_else(|| EngineError::Space("扫描尚未完成，暂不能查询切片".to_owned()))?;
    let mut page = rinse_core::space::query_slice(tree, query);
    let excluded_paths = crate::config::load_config(tree.home())?.excluded_paths;
    mark_excluded_entries(&mut page.entries, &excluded_paths);
    Ok(page)
}

/// 局部摘除节点；供阶段 3 清理成功后调用。
pub fn prune_space_nodes(
    session_id: &str,
    node_ids: &[u32],
) -> Result<SpacePruneResult, EngineError> {
    let slot = lock_session();
    let session = find_session(&slot, session_id)?;
    let mut state = lock_state(&session.state);
    let tree = state
        .tree
        .as_mut()
        .ok_or_else(|| EngineError::Space("扫描尚未完成，暂不能摘除节点".to_owned()))?;
    let removed = tree.prune_nodes(node_ids);
    Ok(SpacePruneResult {
        removed,
        root_alloc_bytes: tree.node(tree.root_id()).map_or(0, |node| node.alloc_bytes),
    })
}

/// 将一个空间页勾选批次安全移入废纸篓，并同步局部树与卷摘要。
///
/// 复用清理页的 executor、废纸篓与 journal；服务端重新解析节点并硬拦截
/// 受保护路径与云端占位项，不信任 Swift 侧传入的保护态。
///
/// # Errors
///
/// 会话不存在、扫描尚未完成或整批 journal 无法落盘时返回错误。
pub fn apply_space_nodes(
    session_id: &str,
    node_ids: &[u32],
) -> Result<SpaceApplyReport, EngineError> {
    apply_space_nodes_with(
        session_id,
        node_ids,
        &FileSystemTrashMover,
        &FileJournalStore,
        &LibprocUsageProbe,
        &SystemClock,
    )
}

/// 可注入废纸篓、journal、占用探测与时钟的版本。
///
/// # Errors
///
/// 同 [`apply_space_nodes`]。
#[expect(
    clippy::too_many_arguments,
    reason = "与清理用例一致，注入四个可替换的基础设施依赖，便于内存单测"
)]
pub fn apply_space_nodes_with(
    session_id: &str,
    node_ids: &[u32],
    mover: &dyn TrashMover,
    journals: &dyn JournalStore,
    probe: &dyn PathUsageProbe,
    clock: &dyn Clock,
) -> Result<SpaceApplyReport, EngineError> {
    let plan = plan_space_apply(session_id, node_ids)?;
    let base = if plan.request.items.is_empty() {
        empty_apply_report()
    } else {
        crate::clean::apply_with(&plan.request, mover, journals, probe, clock)?
    };
    let (apply, trashed_nodes, trashed_alloc_bytes) = merge_apply_outcomes(
        base,
        &plan.candidates,
        plan.finding_ids,
        &plan.keep_one_ids,
        &plan.excluded_ids,
    );

    // 第一段锁已在 plan_space_apply 内释放；磁盘 I/O 结束后再短暂加锁摘除节点。
    let (pruned_count, root_alloc_bytes, volume) =
        prune_space_session(session_id, &trashed_nodes, trashed_alloc_bytes);
    Ok(SpaceApplyReport {
        apply,
        pruned_count,
        root_alloc_bytes,
        volume,
    })
}

struct SpaceApplyPlan {
    request: ApplyRequest,
    candidates: Vec<SpaceApplyCandidate>,
    finding_ids: Vec<String>,
    keep_one_ids: HashSet<u32>,
    excluded_ids: HashSet<u32>,
}

fn plan_space_apply(session_id: &str, node_ids: &[u32]) -> Result<SpaceApplyPlan, EngineError> {
    let slot = lock_session();
    let session = find_session(&slot, session_id)?;
    let state = lock_state(&session.state);
    let tree = state
        .tree
        .as_ref()
        .ok_or_else(|| EngineError::Space("扫描尚未完成，暂不能清理".to_owned()))?;
    let home = tree.home().to_path_buf();
    let candidates = tree.resolve_apply_candidates(node_ids);
    let excluded_paths = crate::config::load_config(&home)?.excluded_paths;
    let excluded_ids: HashSet<u32> = candidates
        .iter()
        .filter(|candidate| {
            is_path_excluded(&candidate.path, &excluded_paths)
                || excluded_paths
                    .iter()
                    .any(|excluded| excluded.starts_with(&candidate.path))
        })
        .map(|candidate| candidate.node_id)
        .collect();
    let keep_one_ids = state
        .duplicates
        .page
        .as_ref()
        .map_or_else(HashSet::new, |page| {
            enforce_keep_one_guard(&candidates, &page.groups)
        });
    let mut items = Vec::new();
    let mut finding_ids = Vec::with_capacity(candidates.len());
    for candidate in &candidates {
        let finding_id = format!("space-{session_id}-{}", candidate.node_id);
        finding_ids.push(finding_id.clone());
        if excluded_ids.contains(&candidate.node_id)
            || candidate.is_protected
            || candidate.is_dataless
            || keep_one_ids.contains(&candidate.node_id)
        {
            continue;
        }
        items.push(ApplyItem {
            finding_id,
            path: candidate.path.clone(),
            bytes: candidate.alloc_bytes,
            risk: Risk::Caution,
            action: CleanAction::MoveToTrash,
        });
    }
    let request = ApplyRequest {
        home,
        scope_label: "空间透视".to_owned(),
        allow_caution: !items.is_empty(),
        items,
    };

    // 复制完 home 与候选项后立刻释放会话锁，磁盘 I/O 全程不持有全局锁。
    drop(state);
    drop(slot);
    Ok(SpaceApplyPlan {
        request,
        candidates,
        finding_ids,
        keep_one_ids,
        excluded_ids,
    })
}

fn merge_apply_outcomes(
    base: ApplyReport,
    candidates: &[SpaceApplyCandidate],
    finding_ids: Vec<String>,
    keep_one_ids: &HashSet<u32>,
    excluded_ids: &HashSet<u32>,
) -> (ApplyReport, Vec<u32>, u64) {
    let mut outcomes = Vec::with_capacity(candidates.len());
    let mut safe_outcomes = base.outcomes.clone().into_iter();
    let mut trashed_nodes = Vec::new();
    let mut trashed_alloc_bytes = 0_u64;
    for (candidate, finding_id) in candidates.iter().zip(finding_ids) {
        let outcome = if excluded_ids.contains(&candidate.node_id) {
            skipped_outcome(
                finding_id,
                candidate,
                "已在排除列表中",
                Some(ApplySkipCode::RiskDenied),
            )
        } else if keep_one_ids.contains(&candidate.node_id) {
            skipped_outcome(
                finding_id,
                candidate,
                "每组重复文件至少保留 1 份，已自动保留最后一份副本",
                Some(ApplySkipCode::RiskDenied),
            )
        } else if candidate.is_protected {
            skipped_outcome(
                finding_id,
                candidate,
                "受保护路径，空间页不会删除",
                Some(ApplySkipCode::RiskDenied),
            )
        } else if candidate.is_dataless {
            skipped_outcome(finding_id, candidate, "仅为云端占位，不占本地空间", None)
        } else {
            safe_outcomes.next().unwrap_or_else(|| {
                skipped_outcome(finding_id, candidate, "执行器未返回该节点的结果", None)
            })
        };
        if outcome.status == ApplyStatus::Trashed {
            trashed_nodes.push(candidate.node_id);
            trashed_alloc_bytes = trashed_alloc_bytes.saturating_add(candidate.alloc_bytes);
        }
        outcomes.push(outcome);
    }
    let mut apply = base;
    apply.outcomes = outcomes;
    recount_apply(&mut apply);
    (apply, trashed_nodes, trashed_alloc_bytes)
}

fn prune_space_session(
    session_id: &str,
    trashed_nodes: &[u32],
    trashed_alloc_bytes: u64,
) -> (u32, u64, Option<rinse_core::space::SpaceVolumeSummary>) {
    let slot = lock_session();
    let Some(session) = slot.as_ref().filter(|session| session.id == session_id) else {
        return (0, 0, None);
    };
    let mut state = lock_state(&session.state);
    let (pruned_count, root_alloc_bytes) = {
        let Some(tree) = state.tree.as_mut() else {
            return (0, 0, None);
        };
        let pruned = tree.prune_nodes(trashed_nodes);
        let root = tree.node(tree.root_id()).map_or(0, |node| node.alloc_bytes);
        (pruned, root)
    };
    if let Some(page) = state.duplicates.page.as_mut() {
        page.prune_nodes(trashed_nodes);
    }
    if let Some(volume) = state.volume.as_mut() {
        volume.scanned_bytes = volume.scanned_bytes.saturating_sub(trashed_alloc_bytes);
        volume.unscanned_or_protected_bytes = volume
            .unscanned_or_protected_bytes
            .saturating_add(trashed_alloc_bytes);
    }
    (pruned_count, root_alloc_bytes, state.volume.clone())
}

/// 显式释放会话；取消仍在运行的扫描并等待线程退出。
pub fn free_space_session(session_id: &str) -> Result<SpaceSessionFreeResponse, EngineError> {
    let mut slot = lock_session();
    let Some(session) = slot.as_ref() else {
        return Ok(SpaceSessionFreeResponse { released: false });
    };
    if session.id != session_id {
        return Err(EngineError::Space("会话 ID 不匹配".to_owned()));
    }
    let Some(mut session) = slot.take() else {
        return Ok(SpaceSessionFreeResponse { released: false });
    };
    drop(slot);
    stop_duplicates(&mut session);
    session.cancel.store(true, Ordering::Relaxed);
    if let Some(handle) = session.handle.take() {
        let _ = handle.join();
    }
    Ok(SpaceSessionFreeResponse { released: true })
}

fn release_existing() {
    let old = lock_session().take();
    let Some(mut old) = old else {
        return;
    };
    stop_duplicates(&mut old);
    old.cancel.store(true, Ordering::Relaxed);
    if let Some(handle) = old.handle.take() {
        let _ = handle.join();
    }
}

pub(crate) fn find_session<'a>(
    slot: &'a Option<ActiveSpaceSession>,
    session_id: &str,
) -> Result<&'a ActiveSpaceSession, EngineError> {
    slot.as_ref()
        .filter(|session| session.id == session_id)
        .ok_or_else(|| EngineError::Space("空间扫描会话不存在或已释放".to_owned()))
}

fn next_session_id() -> String {
    let counter = SESSION_COUNTER.fetch_add(1, Ordering::Relaxed);
    format!("space-{}-{counter}", unix_now())
}

pub(crate) fn lock_session() -> MutexGuard<'static, Option<ActiveSpaceSession>> {
    SPACE_SESSION.lock().unwrap_or_else(PoisonError::into_inner)
}

pub(crate) fn lock_state(state: &Arc<Mutex<SessionState>>) -> MutexGuard<'_, SessionState> {
    state.lock().unwrap_or_else(PoisonError::into_inner)
}

#[cfg(test)]
#[path = "space_apply_tests.rs"]
mod space_apply_tests;
