//! 空间快照与启发式诊断的只读用例。
//!
//! 两个入口都不修改会话、树或卷；快照查询先释放全局锁，再执行平台命令。

use std::path::{Path, PathBuf};

use rinse_ai::{
    HeuristicSpacePolicy, SpaceCategoryStats, SpaceDiagnosisDirectory, SpaceDiagnosisSummary,
    SpaceInsightPolicy,
};
use rinse_core::space::{
    SpaceEntryDto, SpaceInsightReport, SpaceNodeKind, SpaceSliceKind, SpaceSliceQuery,
    SpaceSnapshotReport, SpaceSortBy, query_slice,
};
use rinse_macos::list_apfs_snapshots;

use crate::error::EngineError;
use crate::space_service::{find_session, lock_session, lock_state};

/// 查询指定卷的 APFS 本地快照。
///
/// `mount_point` 优先；否则用活跃会话的根路径推导挂载点；都为空时查询 `/`。
pub fn list_space_snapshots(
    session_id: Option<&str>,
    mount_point: Option<&Path>,
) -> Result<SpaceSnapshotReport, EngineError> {
    let target = if let Some(path) = mount_point {
        path.to_path_buf()
    } else if let Some(id) = session_id {
        session_root(id)?
    } else {
        PathBuf::from("/")
    };
    Ok(list_apfs_snapshots(&target)?)
}

/// 为活跃空间会话生成脱敏的启发式诊断。
pub fn get_space_insight(session_id: &str) -> Result<SpaceInsightReport, EngineError> {
    let summary = {
        let slot = lock_session();
        let session = find_session(&slot, session_id)?;
        let state = lock_state(&session.state);
        let tree = state
            .tree
            .as_ref()
            .ok_or_else(|| EngineError::Space("扫描尚未完成，暂无空间诊断".to_owned()))?;
        let root = tree.root_id();
        let root_node = tree
            .node(root)
            .ok_or_else(|| EngineError::Space("空间根节点不存在".to_owned()))?;
        let volume = state.volume.as_ref();
        let top_directories = tree
            .list_children(root, SpaceSortBy::AllocBytesDesc, 8)
            .map(|page| page.entries)
            .unwrap_or_default()
            .into_iter()
            .filter(|entry| entry.kind == SpaceNodeKind::Dir)
            .map(directory)
            .collect();
        SpaceDiagnosisSummary {
            scope_label: scope_label(tree.root_path(), tree.home()),
            scanned_bytes: volume.map_or(root_node.alloc_bytes, |summary| summary.scanned_bytes),
            total_bytes: volume.map_or(0, |summary| summary.total_bytes),
            inaccessible_dir_count: volume.map_or(0, |summary| summary.inaccessible_dir_count),
            top_directories,
            large_files: category(tree, SpaceSliceKind::LargeFiles),
            stale_files: category(tree, SpaceSliceKind::StaleFiles),
            installers_archives: category(tree, SpaceSliceKind::InstallersArchives),
        }
    };
    let advice = HeuristicSpacePolicy.explain(&summary);
    Ok(SpaceInsightReport {
        policy: advice.policy,
        headline: advice.headline,
        notes: advice.notes,
    })
}

fn session_root(session_id: &str) -> Result<PathBuf, EngineError> {
    let slot = lock_session();
    let session = find_session(&slot, session_id)?;
    let state = lock_state(&session.state);
    state
        .tree
        .as_ref()
        .map(|tree| tree.root_path().to_path_buf())
        .ok_or_else(|| EngineError::Space("扫描尚未完成，暂无挂载点".to_owned()))
}

fn scope_label(root: &Path, home: &Path) -> String {
    if root == home {
        return "主目录".to_owned();
    }
    if root == Path::new("/System/Volumes/Data") || root == Path::new("/") {
        return "整个磁盘".to_owned();
    }
    root.file_name().map_or_else(
        || root.display().to_string(),
        |name| name.to_string_lossy().into_owned(),
    )
}

fn directory(entry: SpaceEntryDto) -> SpaceDiagnosisDirectory {
    SpaceDiagnosisDirectory {
        name: entry.name,
        alloc_bytes: entry.alloc_bytes,
    }
}

fn category(tree: &rinse_core::space::SpaceTree, kind: SpaceSliceKind) -> SpaceCategoryStats {
    let page = query_slice(
        tree,
        &SpaceSliceQuery {
            kind,
            min_alloc_bytes: None,
            older_than_days: None,
            sort: SpaceSortBy::AllocBytesDesc,
            limit: 0,
        },
    );
    SpaceCategoryStats {
        count: page.total_count,
        alloc_bytes: page.total_alloc_bytes,
    }
}
