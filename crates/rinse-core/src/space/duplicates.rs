//! 重复文件查重的数据契约、候选采集与纯逻辑后处理。
//!
//! 这一层不打开文件、不做哈希，也不向废纸篓写任何东西；只负责把活跃空间树
//! 裁剪成可安全读取的候选，并把平台层算出的哈希组整理成稳定的页面契约。

use std::collections::{BTreeMap, HashSet};
use std::path::{Path, PathBuf};

use serde::{Deserialize, Serialize};

use super::model::{SpaceApplyCandidate, SpaceEntryDto, SpaceNodeKind, SpaceTagFlags};
use super::tree::{NONE, SpaceTree};

/// 重复文件查重状态。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum SpaceDuplicateStatus {
    /// 尚未开始。
    Idle,
    /// 正在执行三级漏斗。
    Scanning,
    /// 已完成。
    Completed,
    /// 已取消。
    Cancelled,
    /// 失败。
    Failed,
}

/// 三级漏斗当前阶段。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum SpaceDuplicateStage {
    /// 按逻辑体积分组。
    GroupingBySize,
    /// 头尾 4 KiB 局部哈希。
    PartialHashing,
    /// BLAKE3 全量哈希。
    FullHashing,
    /// 已完成。
    Finished,
}

/// 查重进度。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct SpaceDuplicateProgress {
    /// 当前阶段。
    pub stage: SpaceDuplicateStage,
    /// 通过体积门槛的候选文件数。
    pub candidates_count: u64,
    /// 当前阶段已处理的文件数。
    pub hashed_files: u64,
    /// 当前阶段待处理的文件总数。
    pub total_to_hash: u64,
    /// 累计读取并哈希的字节数。
    pub bytes_hashed: u64,
    /// 已确认的重复组数。
    pub groups_found: u32,
    /// 已耗时毫秒。
    pub elapsed_ms: u64,
}

impl Default for SpaceDuplicateProgress {
    fn default() -> Self {
        Self {
            stage: SpaceDuplicateStage::GroupingBySize,
            candidates_count: 0,
            hashed_files: 0,
            total_to_hash: 0,
            bytes_hashed: 0,
            groups_found: 0,
            elapsed_ms: 0,
        }
    }
}

/// 一组内容完全相同的文件。
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct SpaceDuplicateGroup {
    /// 组 ID；使用完整 BLAKE3 摘要，保证组内唯一。
    pub group_id: String,
    /// 完整 BLAKE3 十六进制摘要。
    pub content_hash: String,
    /// 单文件逻辑大小。
    pub logical_bytes: u64,
    /// 保留一份后最多可释放的物理字节数。
    pub reclaimable_bytes: u64,
    /// 组内副本，按修改时间升序、再按路径升序。
    pub entries: Vec<SpaceEntryDto>,
}

/// 一页重复文件结果。
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct SpaceDuplicatePage {
    /// 本次查重使用的逻辑体积门槛。
    pub min_bytes: u64,
    /// 重复组数。
    pub total_groups: u32,
    /// 组内副本总数。
    pub total_duplicate_files: u32,
    /// 全部组最多可释放的物理字节数。
    pub total_reclaimable_bytes: u64,
    /// 按可释放空间、逻辑大小、内容摘要排序的组。
    pub groups: Vec<SpaceDuplicateGroup>,
}

impl SpaceDuplicatePage {
    /// 从页面移除已摘除节点，并自动解散剩余不足两份的组。
    pub fn prune_nodes(&mut self, removed_ids: &[u32]) {
        let removed: HashSet<u32> = removed_ids.iter().copied().collect();
        if removed.is_empty() {
            return;
        }
        self.groups.retain_mut(|group| {
            group.entries.retain(|entry| !removed.contains(&entry.id));
            group.entries.len() >= 2
        });
        for group in &mut self.groups {
            group.reclaimable_bytes = reclaimable_bytes(&group.entries);
        }
        self.recount();
    }

    fn recount(&mut self) {
        self.total_groups = u32::try_from(self.groups.len()).unwrap_or(u32::MAX);
        self.total_duplicate_files = self.groups.iter().fold(0_u32, |total, group| {
            total.saturating_add(u32::try_from(group.entries.len()).unwrap_or(u32::MAX))
        });
        self.total_reclaimable_bytes = self.groups.iter().fold(0_u64, |total, group| {
            total.saturating_add(group.reclaimable_bytes)
        });
    }
}

/// 查重快照。
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct SpaceDuplicateSnapshot {
    /// 会话 ID。
    pub session_id: String,
    /// 当前状态。
    pub status: SpaceDuplicateStatus,
    /// 当前进度。
    pub progress: SpaceDuplicateProgress,
    /// 完成后的页面。
    pub page: Option<SpaceDuplicatePage>,
    /// 失败原因。
    pub error: Option<String>,
}

/// 从空间树交给平台层读取的纯候选。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SpaceDuplicateCandidate {
    /// 树节点 ID。
    pub node_id: u32,
    /// 可安全打开的真实路径。
    pub path: PathBuf,
    /// 逻辑字节数。
    pub logical_bytes: u64,
    /// 物理分配字节数。
    pub alloc_bytes: u64,
}

/// 平台层算出的哈希组，只带节点 ID 与内容摘要。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SpaceDuplicateHashGroup {
    /// 完整 BLAKE3 十六进制摘要。
    pub content_hash: String,
    /// 组内节点 ID。
    pub node_ids: Vec<u32>,
}

impl SpaceTree {
    /// 采集体积达到门槛、且至少有两个同体积兄弟候选的文件。
    ///
    /// 云端占位、硬链接后续副本、非普通文件与已摘除节点一律不进入候选。
    #[must_use]
    pub fn collect_duplicate_candidates(&self, min_bytes: u64) -> Vec<SpaceDuplicateCandidate> {
        if min_bytes == 0 {
            return Vec::new();
        }
        let mut buckets: BTreeMap<u64, Vec<SpaceDuplicateCandidate>> = BTreeMap::new();
        for node in self.nodes() {
            if node.id == self.root_id()
                || node.parent == NONE
                || node.kind != SpaceNodeKind::File
                || node.tags.contains(SpaceTagFlags::DATALESS)
                || node.tags.contains(SpaceTagFlags::HARDLINK_DUP)
                || node.logical_bytes < min_bytes
            {
                continue;
            }
            let Some(path) = self.path_of(node.id) else {
                continue;
            };
            buckets
                .entry(node.logical_bytes)
                .or_default()
                .push(SpaceDuplicateCandidate {
                    node_id: node.id,
                    path,
                    logical_bytes: node.logical_bytes,
                    alloc_bytes: node.alloc_bytes,
                });
        }
        buckets
            .into_values()
            .filter(|bucket| bucket.len() >= 2)
            .flatten()
            .collect()
    }
}

/// 把平台层哈希组整理成稳定页面；缺失或已摘除节点会被跳过。
#[must_use]
pub fn build_duplicate_page(
    tree: &SpaceTree,
    min_bytes: u64,
    hashes: &[SpaceDuplicateHashGroup],
) -> SpaceDuplicatePage {
    let mut groups = Vec::new();
    for hash_group in hashes {
        let mut entries: Vec<(SpaceEntryDto, u64)> = hash_group
            .node_ids
            .iter()
            .filter_map(|id| {
                let node = tree.node(*id)?;
                if node.parent == NONE || node.kind != SpaceNodeKind::File {
                    return None;
                }
                Some((tree.entry_dto(node, 0), node.logical_bytes))
            })
            .collect();
        if entries.len() < 2 {
            continue;
        }
        entries.sort_by(|left, right| {
            left.0
                .modified_unix
                .cmp(&right.0.modified_unix)
                .then_with(|| left.0.path.cmp(&right.0.path))
        });
        let logical_bytes = entries[0].1;
        let deduped: Vec<SpaceEntryDto> = entries.into_iter().map(|(entry, _)| entry).collect();
        groups.push(SpaceDuplicateGroup {
            group_id: hash_group.content_hash.clone(),
            content_hash: hash_group.content_hash.clone(),
            logical_bytes,
            reclaimable_bytes: reclaimable_bytes(&deduped),
            entries: deduped,
        });
    }
    groups.sort_by(|left, right| {
        right
            .reclaimable_bytes
            .cmp(&left.reclaimable_bytes)
            .then_with(|| right.logical_bytes.cmp(&left.logical_bytes))
            .then_with(|| left.content_hash.cmp(&right.content_hash))
    });
    let mut page = SpaceDuplicatePage {
        min_bytes,
        total_groups: 0,
        total_duplicate_files: 0,
        total_reclaimable_bytes: 0,
        groups,
    };
    page.recount();
    page
}

/// 检查清理候选是否会删光某个重复组，返回需要跳过的候选节点。
///
/// 对父目录覆盖整组的情况，会跳过覆盖最早期副本的候选，宁可少删也绝不删光。
#[must_use]
pub fn enforce_keep_one_guard(
    candidates: &[SpaceApplyCandidate],
    groups: &[SpaceDuplicateGroup],
) -> HashSet<u32> {
    let mut guarded = HashSet::new();
    for group in groups {
        if group.entries.is_empty() {
            continue;
        }
        let deletable: Vec<&SpaceApplyCandidate> = candidates
            .iter()
            .filter(|candidate| !candidate.is_protected && !candidate.is_dataless)
            .collect();
        let all_covered = group.entries.iter().all(|entry| {
            deletable
                .iter()
                .any(|candidate| covers_path(&candidate.path, &entry.path))
        });
        if !all_covered {
            continue;
        }
        let first = &group.entries[0];
        for candidate in deletable
            .iter()
            .filter(|candidate| covers_path(&candidate.path, &first.path))
        {
            guarded.insert(candidate.node_id);
        }
    }
    guarded
}

fn covers_path(parent: &Path, child: &str) -> bool {
    let parent = parent.to_string_lossy();
    child == parent
        || child
            .strip_prefix(parent.as_ref())
            .is_some_and(|rest| rest.starts_with('/'))
}

fn reclaimable_bytes(entries: &[SpaceEntryDto]) -> u64 {
    let total = entries
        .iter()
        .fold(0_u64, |sum, entry| sum.saturating_add(entry.alloc_bytes));
    let kept = entries
        .iter()
        .map(|entry| entry.alloc_bytes)
        .max()
        .unwrap_or(0);
    total.saturating_sub(kept)
}
