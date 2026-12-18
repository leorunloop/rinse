//! 基于同一棵空间树的只读快捷切片。

use super::model::{
    SpaceEntryDto, SpaceNode, SpaceNodeKind, SpaceSliceKind, SpaceSlicePage, SpaceSliceQuery,
    SpaceSortBy, SpaceTagFlags,
};
use super::tree::{NONE, SpaceTree};
use crate::unix_now;

/// 大文件默认门槛：100 MB（十进制）。
pub const DEFAULT_LARGE_FILE_BYTES: u64 = 100_000_000;
/// 久未变动默认门槛：180 天。
pub const DEFAULT_STALE_DAYS: u32 = 180;
/// 久未变动文件默认体积门槛：50 MB。
pub const DEFAULT_STALE_MIN_BYTES: u64 = 50_000_000;

/// 查询一个快捷切片。
#[must_use]
pub fn query_slice(tree: &SpaceTree, query: &SpaceSliceQuery) -> SpaceSlicePage {
    let min_alloc_bytes = match query.kind {
        SpaceSliceKind::LargeFiles => query.min_alloc_bytes.unwrap_or(DEFAULT_LARGE_FILE_BYTES),
        SpaceSliceKind::StaleFiles => query.min_alloc_bytes.unwrap_or(DEFAULT_STALE_MIN_BYTES),
        SpaceSliceKind::InstallersArchives
        | SpaceSliceKind::BuildArtifacts
        | SpaceSliceKind::MediaProjects
        | SpaceSliceKind::ModelImages => query.min_alloc_bytes.unwrap_or(0),
    };
    let older_than_days = match query.kind {
        SpaceSliceKind::StaleFiles => Some(query.older_than_days.unwrap_or(DEFAULT_STALE_DAYS)),
        SpaceSliceKind::LargeFiles
        | SpaceSliceKind::InstallersArchives
        | SpaceSliceKind::BuildArtifacts
        | SpaceSliceKind::MediaProjects
        | SpaceSliceKind::ModelImages => None,
    };
    let cutoff = older_than_days
        .map(|days| unix_now().saturating_sub(u64::from(days).saturating_mul(86_400)));

    let mut matches = Vec::new();
    for node in tree.nodes() {
        if node.id == tree.root_id()
            || node.parent == NONE
            || node.tags.contains(SpaceTagFlags::PROTECTED)
            || node.tags.contains(SpaceTagFlags::DATALESS)
        {
            continue;
        }
        if !kind_matches(query.kind, node.kind) {
            continue;
        }
        if node.alloc_bytes < min_alloc_bytes {
            continue;
        }
        if !tag_matches(tree, query.kind, node) {
            continue;
        }
        if let Some(cutoff) = cutoff
            && (node.modified_unix == 0 || node.modified_unix >= cutoff)
        {
            continue;
        }
        matches.push(node.id);
    }

    let total_alloc_bytes = matches
        .iter()
        .filter_map(|id| tree.node(*id))
        .fold(0_u64, |sum, node| sum.saturating_add(node.alloc_bytes));
    let total_count = u32::try_from(matches.len()).unwrap_or(u32::MAX);
    let mut entries: Vec<SpaceEntryDto> = matches
        .into_iter()
        .filter_map(|id| tree.node(id))
        .map(|node| tree.entry_dto(node, total_alloc_bytes))
        .collect();
    sort_entries(&mut entries, query.sort);
    let limit = usize::try_from(query.limit).unwrap_or(usize::MAX);
    entries.truncate(limit);
    SpaceSlicePage {
        kind: query.kind,
        min_alloc_bytes,
        older_than_days,
        total_count,
        total_alloc_bytes,
        entries,
    }
}

/// 该切片是否接受这种节点形态：构建产物以目录聚合，其余只看文件与包。
fn kind_matches(slice: SpaceSliceKind, kind: SpaceNodeKind) -> bool {
    match slice {
        SpaceSliceKind::BuildArtifacts => {
            matches!(
                kind,
                SpaceNodeKind::Dir | SpaceNodeKind::File | SpaceNodeKind::Bundle
            )
        }
        SpaceSliceKind::LargeFiles
        | SpaceSliceKind::StaleFiles
        | SpaceSliceKind::InstallersArchives
        | SpaceSliceKind::MediaProjects
        | SpaceSliceKind::ModelImages => {
            matches!(kind, SpaceNodeKind::File | SpaceNodeKind::Bundle)
        }
    }
}

/// 该节点是否属于切片语义。构建产物只在最外层命中，嵌套的构建目录被祖先去重。
fn tag_matches(tree: &SpaceTree, slice: SpaceSliceKind, node: &SpaceNode) -> bool {
    match slice {
        SpaceSliceKind::LargeFiles | SpaceSliceKind::StaleFiles => true,
        SpaceSliceKind::InstallersArchives => node.tags.contains(SpaceTagFlags::INSTALLER_ARCHIVE),
        SpaceSliceKind::MediaProjects => node.tags.contains(SpaceTagFlags::MEDIA_PROJECT),
        SpaceSliceKind::ModelImages => node.tags.contains(SpaceTagFlags::MODEL_IMAGE),
        SpaceSliceKind::BuildArtifacts => {
            node.tags.contains(SpaceTagFlags::BUILD_ARTIFACT)
                && !ancestor_has_tag(tree, node, SpaceTagFlags::BUILD_ARTIFACT)
        }
    }
}

/// 沿父链向上查找是否已有命中同一标签的祖先。
fn ancestor_has_tag(tree: &SpaceTree, node: &SpaceNode, flag: SpaceTagFlags) -> bool {
    let mut parent = node.parent;
    while parent != NONE {
        let Some(ancestor) = tree.node(parent) else {
            return false;
        };
        if ancestor.tags.contains(flag) {
            return true;
        }
        parent = ancestor.parent;
    }
    false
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
mod tests {
    use std::path::PathBuf;

    use super::*;
    use crate::space::model::{SpaceNodeKind, SpaceTagFlags};

    fn tree() -> SpaceTree {
        let mut tree = SpaceTree::new(PathBuf::from("/Users/alice"), PathBuf::from("/Users/alice"));
        let now = unix_now();
        tree.insert_child(
            0,
            "big.mov",
            SpaceNodeKind::File,
            200_000_000,
            200_000_000,
            now,
            SpaceTagFlags::MEDIA_PROJECT,
        );
        tree.insert_child(
            0,
            "old.dmg",
            SpaceNodeKind::File,
            120_000_000,
            120_000_000,
            now.saturating_sub(400 * 86_400),
            SpaceTagFlags::INSTALLER_ARCHIVE,
        );
        tree.insert_child(
            0,
            "small.zip",
            SpaceNodeKind::File,
            10_000_000,
            10_000_000,
            now.saturating_sub(400 * 86_400),
            SpaceTagFlags::INSTALLER_ARCHIVE,
        );
        tree.finalize_aggregates();
        tree
    }

    #[test]
    fn large_files_respects_threshold_and_sort() {
        let page = query_slice(
            &tree(),
            &SpaceSliceQuery {
                kind: SpaceSliceKind::LargeFiles,
                min_alloc_bytes: None,
                older_than_days: None,
                sort: SpaceSortBy::AllocBytesDesc,
                limit: 10,
            },
        );
        assert_eq!(page.total_count, 2);
        assert_eq!(page.entries[0].name, "big.mov");
    }

    #[test]
    fn stale_files_respects_age_and_size() {
        let page = query_slice(
            &tree(),
            &SpaceSliceQuery {
                kind: SpaceSliceKind::StaleFiles,
                min_alloc_bytes: None,
                older_than_days: None,
                sort: SpaceSortBy::ModifiedAsc,
                limit: 10,
            },
        );
        assert_eq!(page.total_count, 1);
        assert_eq!(page.entries[0].name, "old.dmg");
    }

    #[test]
    fn installers_include_archives_and_limit() {
        let page = query_slice(
            &tree(),
            &SpaceSliceQuery {
                kind: SpaceSliceKind::InstallersArchives,
                min_alloc_bytes: None,
                older_than_days: None,
                sort: SpaceSortBy::AllocBytesDesc,
                limit: 1,
            },
        );
        assert_eq!(page.total_count, 2);
        assert_eq!(page.entries.len(), 1);
    }

    fn tagged_tree() -> SpaceTree {
        let mut tree = SpaceTree::new(PathBuf::from("/Users/alice"), PathBuf::from("/Users/alice"));
        let now = unix_now();
        let node_modules = tree
            .insert_child(
                0,
                "node_modules",
                SpaceNodeKind::Dir,
                0,
                0,
                now,
                SpaceTagFlags::BUILD_ARTIFACT,
            )
            .unwrap();
        let nested = tree
            .insert_child(
                node_modules,
                "node_modules",
                SpaceNodeKind::Dir,
                0,
                0,
                now,
                SpaceTagFlags::BUILD_ARTIFACT,
            )
            .unwrap();
        tree.insert_child(
            nested,
            "left-pad.js",
            SpaceNodeKind::File,
            100_000_000,
            100_000_000,
            now,
            SpaceTagFlags::empty(),
        );
        tree.insert_child(
            node_modules,
            "index.js",
            SpaceNodeKind::File,
            1_000,
            1_000,
            now,
            SpaceTagFlags::empty(),
        );
        let target = tree
            .insert_child(
                0,
                "target",
                SpaceNodeKind::Dir,
                0,
                0,
                now,
                SpaceTagFlags::BUILD_ARTIFACT,
            )
            .unwrap();
        tree.insert_child(
            target,
            "debug.bin",
            SpaceNodeKind::File,
            300_000_000,
            300_000_000,
            now,
            SpaceTagFlags::empty(),
        );
        tree.insert_child(
            0,
            "model.gguf",
            SpaceNodeKind::File,
            2_000_000_000,
            2_000_000_000,
            now,
            SpaceTagFlags::MODEL_IMAGE,
        );
        tree.insert_child(
            0,
            "demo.prproj",
            SpaceNodeKind::Bundle,
            1_000_000_000,
            1_000_000_000,
            now,
            SpaceTagFlags::MEDIA_PROJECT,
        );
        tree.finalize_aggregates();
        tree
    }

    #[test]
    fn build_artifacts_match_directories_and_dedupe_nested() {
        let page = query_slice(
            &tagged_tree(),
            &SpaceSliceQuery {
                kind: SpaceSliceKind::BuildArtifacts,
                min_alloc_bytes: None,
                older_than_days: None,
                sort: SpaceSortBy::AllocBytesDesc,
                limit: 10,
            },
        );
        assert_eq!(page.total_count, 2);
        let names: Vec<&str> = page
            .entries
            .iter()
            .map(|entry| entry.name.as_str())
            .collect();
        assert!(names.contains(&"node_modules"));
        assert!(names.contains(&"target"));
        // 嵌套的 node_modules 不得单独计数。
        assert_eq!(
            names.iter().filter(|name| **name == "node_modules").count(),
            1
        );
    }

    #[test]
    fn media_projects_and_model_images_slices() {
        let media = query_slice(
            &tagged_tree(),
            &SpaceSliceQuery {
                kind: SpaceSliceKind::MediaProjects,
                min_alloc_bytes: None,
                older_than_days: None,
                sort: SpaceSortBy::AllocBytesDesc,
                limit: 10,
            },
        );
        assert_eq!(media.total_count, 1);
        assert_eq!(media.entries[0].name, "demo.prproj");

        let models = query_slice(
            &tagged_tree(),
            &SpaceSliceQuery {
                kind: SpaceSliceKind::ModelImages,
                min_alloc_bytes: None,
                older_than_days: None,
                sort: SpaceSortBy::AllocBytesDesc,
                limit: 10,
            },
        );
        assert_eq!(models.total_count, 1);
        assert_eq!(models.entries[0].name, "model.gguf");
    }
}
