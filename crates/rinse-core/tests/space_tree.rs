//! Arena 空间树的聚合、列表与局部摘除测试。

#![expect(
    clippy::expect_used,
    reason = "测试夹具的插入失败意味着用例前提不成立，直接 panic 并指出位置"
)]

use std::path::PathBuf;

use rinse_core::space::{
    SpaceNodeKind, SpaceSliceKind, SpaceSliceQuery, SpaceSortBy, SpaceTagFlags, SpaceTree,
    query_slice,
};

fn tree() -> SpaceTree {
    let mut tree = SpaceTree::new(PathBuf::from("/Users/alice"), PathBuf::from("/Users/alice"));
    let downloads = tree
        .insert_child(
            tree.root_id(),
            "Downloads",
            SpaceNodeKind::Dir,
            0,
            0,
            100,
            SpaceTagFlags::empty(),
        )
        .expect("目录");
    tree.insert_child(
        downloads,
        "old.dmg",
        SpaceNodeKind::File,
        300,
        400,
        50,
        SpaceTagFlags::INSTALLER_ARCHIVE,
    )
    .expect("文件");
    let project = tree
        .insert_child(
            tree.root_id(),
            "Project",
            SpaceNodeKind::Dir,
            0,
            0,
            200,
            SpaceTagFlags::empty(),
        )
        .expect("目录");
    tree.insert_child(
        project,
        "build",
        SpaceNodeKind::Dir,
        0,
        0,
        300,
        SpaceTagFlags::BUILD_ARTIFACT,
    )
    .expect("构建目录");
    tree.finalize_aggregates();
    tree
}

#[test]
fn aggregates_bottom_up_and_restores_paths() {
    let tree = tree();
    assert_eq!(tree.node(0).expect("根").alloc_bytes, 300);
    assert_eq!(tree.node(0).expect("根").item_count, 1);
    assert_eq!(
        tree.path_of(1).expect("路径"),
        PathBuf::from("/Users/alice/Downloads")
    );
    assert_eq!(tree.breadcrumbs(1).expect("面包屑").len(), 2);
}

#[test]
fn list_children_sorts_and_truncates() {
    let tree = tree();
    let page = tree
        .list_children(0, SpaceSortBy::AllocBytesDesc, 1)
        .expect("列表");
    assert_eq!(page.total_count, 2);
    assert_eq!(page.entries.len(), 1);
    assert_eq!(page.entries[0].name, "Downloads");
    assert!(page.entries[0].share_ratio > 0.9);
}

#[test]
fn prune_deduplicates_nested_selection_and_subtracts() {
    let mut tree = tree();
    let removed = tree.prune_nodes(&[1, 2]);
    assert_eq!(removed, 1);
    assert_eq!(tree.node(0).expect("根").alloc_bytes, 0);
    assert_eq!(tree.node(0).expect("根").item_count, 0);
    assert!(tree.list_children(0, SpaceSortBy::NameAsc, 10).is_some());
}

#[test]
fn prune_removes_only_selected_sibling() {
    let mut tree = tree();
    let removed = tree.prune_nodes(&[1]);
    assert_eq!(removed, 1);
    let page = tree
        .list_children(0, SpaceSortBy::NameAsc, 10)
        .expect("列表");
    assert_eq!(page.total_count, 1);
    assert_eq!(page.entries[0].name, "Project");
    assert_eq!(tree.node(0).expect("根").alloc_bytes, 0);
}

#[test]
fn pruned_descendants_are_absent_from_all_slices() {
    let mut tree = tree();
    tree.prune_nodes(&[1]);
    for kind in [
        SpaceSliceKind::LargeFiles,
        SpaceSliceKind::StaleFiles,
        SpaceSliceKind::InstallersArchives,
    ] {
        let page = query_slice(
            &tree,
            &SpaceSliceQuery {
                kind,
                min_alloc_bytes: Some(0),
                older_than_days: Some(0),
                sort: SpaceSortBy::NameAsc,
                limit: 100,
            },
        );
        assert!(
            page.entries.iter().all(|entry| entry.name != "old.dmg"),
            "{kind:?} 不应返回已摘除子树中的节点"
        );
    }
}

#[test]
fn pruned_node_cannot_be_resolved_again() {
    let mut tree = tree();
    tree.prune_nodes(&[1]);
    assert!(tree.resolve_apply_candidates(&[1, 2]).is_empty());
}
