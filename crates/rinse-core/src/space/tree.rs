//! 紧凑 Arena 空间树：插入、路径还原、聚合、单层列表与局部摘除。

use std::path::{Path, PathBuf};

use super::model::{
    SpaceApplyCandidate, SpaceBreadcrumbItem, SpaceChildrenPage, SpaceEntryDto, SpaceNode,
    SpaceNodeKind, SpaceSortBy, SpaceTagFlags,
};
use super::protect::{guide_for_path, protected_match};

/// 空指针哨兵。
pub(crate) const NONE: u32 = u32::MAX;

/// APFS 数据卷挂载根；与服务端保护规则共用同一套路径映射。
const DATA_VOLUME_ROOT: &str = "/System/Volumes/Data";

/// 一棵只读空间索引树。
#[derive(Debug, Clone)]
pub struct SpaceTree {
    nodes: Vec<SpaceNode>,
    name_pool: Vec<u8>,
    root_path: PathBuf,
    home: PathBuf,
}

impl SpaceTree {
    /// 创建只有根节点的树。
    #[must_use]
    pub fn new(root_path: PathBuf, home: PathBuf) -> Self {
        let root = SpaceNode {
            id: 0,
            parent: NONE,
            first_child: NONE,
            next_sibling: NONE,
            name_offset: 0,
            name_len: 0,
            kind: SpaceNodeKind::Dir,
            tags: SpaceTagFlags::empty(),
            alloc_bytes: 0,
            logical_bytes: 0,
            item_count: 0,
            modified_unix: 0,
        };
        Self {
            nodes: vec![root],
            name_pool: Vec::new(),
            root_path,
            home,
        }
    }

    /// 根节点 ID（恒为 0）。
    #[must_use]
    pub const fn root_id(&self) -> u32 {
        0
    }

    /// 当前节点数。
    #[must_use]
    pub fn len(&self) -> usize {
        self.nodes.len()
    }

    /// 是否只有根节点。
    #[must_use]
    pub fn is_empty(&self) -> bool {
        self.nodes.len() <= 1
    }

    /// 读取一个节点。
    #[must_use]
    pub fn node(&self, id: u32) -> Option<&SpaceNode> {
        self.nodes.get(usize::try_from(id).ok()?)
    }

    /// 全部节点（切片查询用）。
    #[must_use]
    pub fn nodes(&self) -> &[SpaceNode] {
        &self.nodes
    }

    /// 根路径。
    #[must_use]
    pub fn root_path(&self) -> &Path {
        &self.root_path
    }

    /// 扫描时使用的用户主目录。
    #[must_use]
    pub fn home(&self) -> &Path {
        &self.home
    }

    /// 解析一次安全暂存请求的候选节点。
    ///
    /// 只保留父子嵌套中的最上层节点；保护态与云端占位在服务端重新计算，
    /// 不使用客户端传来的布尔值。路径来自数据卷时会映射回系统卷视角。
    #[must_use]
    pub fn resolve_apply_candidates(&self, node_ids: &[u32]) -> Vec<SpaceApplyCandidate> {
        let mut selected: Vec<u32> = node_ids
            .iter()
            .copied()
            .filter(|id| {
                *id != self.root_id() && self.node(*id).is_some_and(|node| node.parent != NONE)
            })
            .collect();
        selected.sort_unstable();
        selected.dedup();
        let mut top_level = Vec::new();
        for id in selected {
            if !self.has_selected_ancestor(id, &top_level) {
                top_level.push(id);
            }
        }
        top_level
            .into_iter()
            .filter_map(|id| {
                let node = self.node(id)?;
                let raw_path = self.path_of(id)?;
                let path = match raw_path.strip_prefix(DATA_VOLUME_ROOT) {
                    Ok(relative) => Path::new("/").join(relative),
                    Err(_) => raw_path,
                };
                let matched = protected_match(&path, &self.home);
                Some(SpaceApplyCandidate {
                    node_id: id,
                    path,
                    alloc_bytes: node.alloc_bytes,
                    is_protected: node.tags.contains(SpaceTagFlags::PROTECTED) || matched.is_some(),
                    is_dataless: node.tags.contains(SpaceTagFlags::DATALESS),
                })
            })
            .collect()
    }

    /// 插入一个子节点，返回新节点 ID。
    ///
    /// 名称超过 `u16::MAX` 字节时返回 `None`；正常文件名不会触发。
    #[expect(
        clippy::too_many_arguments,
        reason = "Arena 插入需要一次性写入节点自有值与语义标签，拆结构反而更绕"
    )]
    pub fn insert_child(
        &mut self,
        parent: u32,
        name: &str,
        kind: SpaceNodeKind,
        alloc_bytes: u64,
        logical_bytes: u64,
        modified_unix: u64,
        tags: SpaceTagFlags,
    ) -> Option<u32> {
        let next_sibling = self.node(parent)?.first_child;
        let name_len = u16::try_from(name.len()).ok()?;
        let name_offset = u32::try_from(self.name_pool.len()).ok()?;
        self.name_pool.extend_from_slice(name.as_bytes());
        let id = u32::try_from(self.nodes.len()).ok()?;
        self.nodes.push(SpaceNode {
            id,
            parent,
            first_child: NONE,
            next_sibling,
            name_offset,
            name_len,
            kind,
            tags,
            alloc_bytes,
            logical_bytes,
            item_count: u32::from(kind == SpaceNodeKind::File),
            modified_unix,
        });
        self.nodes[usize::try_from(parent).ok()?].first_child = id;
        Some(id)
    }

    /// 设置一个节点的聚合值（Bundle 叶级节点使用）。
    #[expect(
        clippy::too_many_arguments,
        reason = "Bundle 聚合值来自子树扫描结果，一次性写入避免中间结构"
    )]
    pub fn set_aggregate(
        &mut self,
        id: u32,
        alloc_bytes: u64,
        logical_bytes: u64,
        item_count: u32,
        modified_unix: u64,
    ) {
        if let Some(node) = self
            .nodes
            .get_mut(usize::try_from(id).unwrap_or(usize::MAX))
        {
            node.alloc_bytes = alloc_bytes;
            node.logical_bytes = logical_bytes;
            node.item_count = item_count;
            node.modified_unix = modified_unix;
        }
    }

    /// 自底向上汇总目录的物理、逻辑、文件数与最新修改时间。
    ///
    /// 只在整棵树构建完成后调用一次。节点的自有值先写入，再逐层加到父节点。
    pub fn finalize_aggregates(&mut self) {
        for index in (1..self.nodes.len()).rev() {
            let parent = self.nodes[index].parent;
            if parent == NONE {
                continue;
            }
            let alloc = self.nodes[index].alloc_bytes;
            let logical = self.nodes[index].logical_bytes;
            let items = self.nodes[index].item_count;
            let modified = self.nodes[index].modified_unix;
            if let Some(parent_node) = self
                .nodes
                .get_mut(usize::try_from(parent).unwrap_or(usize::MAX))
            {
                parent_node.alloc_bytes = parent_node.alloc_bytes.saturating_add(alloc);
                parent_node.logical_bytes = parent_node.logical_bytes.saturating_add(logical);
                parent_node.item_count = parent_node.item_count.saturating_add(items);
                parent_node.modified_unix = parent_node.modified_unix.max(modified);
            }
        }
    }

    /// 还原节点的绝对路径。
    #[must_use]
    pub fn path_of(&self, id: u32) -> Option<PathBuf> {
        let mut names = Vec::new();
        let mut current = id;
        while current != NONE {
            let node = self.node(current)?;
            if current != self.root_id() {
                names.push(self.name_of(node));
            }
            current = node.parent;
        }
        names.reverse();
        let mut path = self.root_path.clone();
        for name in names {
            path.push(name);
        }
        Some(path)
    }

    /// 从根到当前节点的面包屑。
    #[must_use]
    pub fn breadcrumbs(&self, id: u32) -> Option<Vec<SpaceBreadcrumbItem>> {
        let mut chain = Vec::new();
        let mut current = id;
        while current != NONE {
            chain.push(current);
            current = self.node(current)?.parent;
        }
        chain.reverse();
        let mut items = Vec::with_capacity(chain.len());
        for node_id in chain {
            let node = self.node(node_id)?;
            let name = if node_id == self.root_id() {
                self.root_display_name()
            } else {
                self.name_of(node).to_owned()
            };
            items.push(SpaceBreadcrumbItem {
                id: node_id,
                name,
                path: self.path_of(node_id)?.to_string_lossy().into_owned(),
            });
        }
        Some(items)
    }

    /// 返回单层子节点，按体积/修改时间/名称排序并截断。
    #[must_use]
    pub fn list_children(
        &self,
        node_id: u32,
        sort: SpaceSortBy,
        limit: u32,
    ) -> Option<SpaceChildrenPage> {
        let node = self.node(node_id)?;
        let mut entries = Vec::new();
        let mut child = node.first_child;
        while child != NONE {
            let child_node = self.node(child)?;
            entries.push(self.entry_dto(child_node, node.alloc_bytes));
            child = child_node.next_sibling;
        }
        sort_entries(&mut entries, sort);
        let total_count = u32::try_from(entries.len()).unwrap_or(u32::MAX);
        let limit = usize::try_from(limit).unwrap_or(usize::MAX);
        entries.truncate(limit);
        Some(SpaceChildrenPage {
            node_id,
            breadcrumbs: self.breadcrumbs(node_id)?,
            total_alloc_bytes: node.alloc_bytes,
            total_count,
            entries,
        })
    }

    /// 局部摘除节点；父子嵌套只保留最上层，沿父链扣减聚合值。
    ///
    /// 被摘除的节点从兄弟链表断开，ID 不再可达；`nodes` 数组不重排，其他 ID 保持稳定。
    pub fn prune_nodes(&mut self, node_ids: &[u32]) -> u32 {
        let mut selected: Vec<u32> = node_ids
            .iter()
            .copied()
            .filter(|id| {
                *id != self.root_id() && self.node(*id).is_some_and(|node| node.parent != NONE)
            })
            .collect();
        selected.sort_unstable();
        selected.dedup();
        let mut top_level = Vec::new();
        for id in selected {
            if !self.has_selected_ancestor(id, &top_level) {
                top_level.push(id);
            }
        }
        for id in &top_level {
            self.detach_and_subtract(*id);
        }
        u32::try_from(top_level.len()).unwrap_or(u32::MAX)
    }

    fn has_selected_ancestor(&self, id: u32, selected: &[u32]) -> bool {
        let mut current = self.node(id).map(|node| node.parent);
        while let Some(parent) = current {
            if parent == NONE {
                return false;
            }
            if selected.contains(&parent) {
                return true;
            }
            current = self.node(parent).map(|node| node.parent);
        }
        false
    }

    fn detach_and_subtract(&mut self, id: u32) {
        let Some(node) = self.node(id).cloned() else {
            return;
        };
        let parent = node.parent;
        if parent == NONE {
            return;
        }
        let mut subtree = Vec::new();
        let mut stack = vec![id];
        while let Some(current) = stack.pop() {
            let Some(current_node) = self
                .nodes
                .get(usize::try_from(current).unwrap_or(usize::MAX))
            else {
                continue;
            };
            subtree.push(current);
            let mut child = current_node.first_child;
            while child != NONE {
                stack.push(child);
                child = self
                    .nodes
                    .get(usize::try_from(child).unwrap_or(usize::MAX))
                    .map_or(NONE, |child_node| child_node.next_sibling);
            }
        }
        let mut ancestor = parent;
        while ancestor != NONE {
            if let Some(parent_node) = self
                .nodes
                .get_mut(usize::try_from(ancestor).unwrap_or(usize::MAX))
            {
                parent_node.alloc_bytes = parent_node.alloc_bytes.saturating_sub(node.alloc_bytes);
                parent_node.logical_bytes =
                    parent_node.logical_bytes.saturating_sub(node.logical_bytes);
                parent_node.item_count = parent_node.item_count.saturating_sub(node.item_count);
                ancestor = parent_node.parent;
            } else {
                break;
            }
        }
        self.unlink_from_parent(parent, id);
        for removed_id in subtree {
            if let Some(removed) = self
                .nodes
                .get_mut(usize::try_from(removed_id).unwrap_or(usize::MAX))
            {
                removed.parent = NONE;
                removed.first_child = NONE;
                removed.next_sibling = NONE;
                removed.alloc_bytes = 0;
                removed.logical_bytes = 0;
                removed.item_count = 0;
            }
        }
    }

    fn unlink_from_parent(&mut self, parent: u32, id: u32) {
        let next = self
            .nodes
            .get(usize::try_from(id).unwrap_or(usize::MAX))
            .map_or(NONE, |node| node.next_sibling);
        let Some(parent_node) = self
            .nodes
            .get_mut(usize::try_from(parent).unwrap_or(usize::MAX))
        else {
            return;
        };
        if parent_node.first_child == id {
            parent_node.first_child = next;
            return;
        }
        let mut previous = parent_node.first_child;
        while previous != NONE {
            let next = self
                .nodes
                .get(usize::try_from(previous).unwrap_or(usize::MAX))
                .map_or(NONE, |node| node.next_sibling);
            if next == id {
                let after = self
                    .nodes
                    .get(usize::try_from(id).unwrap_or(usize::MAX))
                    .map_or(NONE, |node| node.next_sibling);
                if let Some(previous_node) = self
                    .nodes
                    .get_mut(usize::try_from(previous).unwrap_or(usize::MAX))
                {
                    previous_node.next_sibling = after;
                }
                return;
            }
            previous = next;
        }
    }

    pub(crate) fn entry_dto(&self, node: &SpaceNode, total_alloc: u64) -> SpaceEntryDto {
        let path = self
            .path_of(node.id)
            .unwrap_or_else(|| self.root_path.clone());
        let matched = protected_match(&path, &self.home);
        let protected = node.tags.contains(SpaceTagFlags::PROTECTED) || matched.is_some();
        let share_ratio = if total_alloc == 0 {
            0.0
        } else {
            node.alloc_bytes as f64 / total_alloc as f64
        };
        SpaceEntryDto {
            id: node.id,
            parent_id: node.parent,
            name: self.name_of(node).to_owned(),
            path: path.to_string_lossy().into_owned(),
            kind: node.kind,
            tags: node.tags,
            alloc_bytes: node.alloc_bytes,
            logical_bytes: node.logical_bytes,
            item_count: node.item_count,
            modified_unix: node.modified_unix,
            share_ratio,
            protected,
            protected_reason: matched.map(|matched| matched.reason),
            guide: guide_for_path(&path, &self.home),
        }
    }

    fn root_display_name(&self) -> String {
        self.root_path.file_name().map_or_else(
            || self.root_path.display().to_string(),
            |name| name.to_string_lossy().into_owned(),
        )
    }

    fn name_of<'a>(&'a self, node: &SpaceNode) -> &'a str {
        let start = usize::try_from(node.name_offset).unwrap_or(usize::MAX);
        let len = usize::from(node.name_len);
        self.name_pool
            .get(start..start.saturating_add(len))
            .and_then(|bytes| std::str::from_utf8(bytes).ok())
            .unwrap_or("")
    }
}

fn sort_entries(entries: &mut [SpaceEntryDto], sort: SpaceSortBy) {
    match sort {
        SpaceSortBy::AllocBytesDesc => {
            entries.sort_by_key(|right| std::cmp::Reverse(right.alloc_bytes));
        }
        SpaceSortBy::ModifiedAsc => {
            entries.sort_by_key(|left| left.modified_unix);
        }
        SpaceSortBy::NameAsc => {
            entries.sort_by(|left, right| left.name.cmp(&right.name));
        }
    }
}

#[cfg(test)]
#[path = "tree_tests.rs"]
mod tree_tests;
