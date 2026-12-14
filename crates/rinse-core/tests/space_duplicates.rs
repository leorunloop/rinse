//! 重复文件候选、后处理与“至少保留一份”护栏测试。

#![expect(
    clippy::expect_used,
    reason = "测试夹具的插入失败意味着用例前提不成立，直接 panic 并指出位置"
)]

use std::path::PathBuf;

use rinse_core::space::{
    SpaceApplyCandidate, SpaceDuplicateGroup, SpaceDuplicateHashGroup, SpaceDuplicatePage,
    SpaceNodeKind, SpaceTagFlags, SpaceTree, build_duplicate_page, enforce_keep_one_guard,
};

fn duplicate_tree() -> (SpaceTree, u32, u32, u32, u32, u32, u32, u32) {
    let mut tree = SpaceTree::new(PathBuf::from("/tmp/rinse"), PathBuf::from("/tmp/rinse"));
    let folder = tree
        .insert_child(
            tree.root_id(),
            "folder",
            SpaceNodeKind::Dir,
            0,
            0,
            0,
            SpaceTagFlags::empty(),
        )
        .expect("目录");
    let first = tree
        .insert_child(
            folder,
            "first.bin",
            SpaceNodeKind::File,
            10,
            100,
            1,
            SpaceTagFlags::empty(),
        )
        .expect("首份");
    let second = tree
        .insert_child(
            folder,
            "second.bin",
            SpaceNodeKind::File,
            20,
            100,
            2,
            SpaceTagFlags::empty(),
        )
        .expect("第二份");
    let third = tree
        .insert_child(
            folder,
            "third.bin",
            SpaceNodeKind::File,
            30,
            100,
            3,
            SpaceTagFlags::empty(),
        )
        .expect("第三份");
    let dataless = tree
        .insert_child(
            folder,
            "cloud.bin",
            SpaceNodeKind::File,
            0,
            100,
            4,
            SpaceTagFlags::DATALESS,
        )
        .expect("云端占位");
    let hardlink = tree
        .insert_child(
            folder,
            "link.bin",
            SpaceNodeKind::File,
            0,
            100,
            5,
            SpaceTagFlags::HARDLINK_DUP,
        )
        .expect("硬链接副本");
    let small = tree
        .insert_child(
            folder,
            "small.bin",
            SpaceNodeKind::File,
            1,
            50,
            6,
            SpaceTagFlags::empty(),
        )
        .expect("小文件");
    tree.finalize_aggregates();
    (
        tree, folder, first, second, third, dataless, hardlink, small,
    )
}

fn candidate(tree: &SpaceTree, id: u32) -> SpaceApplyCandidate {
    SpaceApplyCandidate {
        node_id: id,
        path: tree.path_of(id).expect("路径"),
        alloc_bytes: tree.node(id).expect("节点").alloc_bytes,
        is_protected: false,
        is_dataless: false,
    }
}

fn duplicate_page(tree: &SpaceTree, ids: &[u32]) -> SpaceDuplicatePage {
    build_duplicate_page(
        tree,
        1,
        &[SpaceDuplicateHashGroup {
            content_hash: "a".repeat(64),
            node_ids: ids.to_vec(),
        }],
    )
}

#[test]
fn candidates_exclude_dataless_hardlinks_small_and_pruned_nodes() {
    let (mut tree, _folder, first, second, third, _dataless, _hardlink, _small) = duplicate_tree();
    let candidates = tree.collect_duplicate_candidates(100);
    assert_eq!(candidates.len(), 3);
    assert!(candidates.iter().all(|item| item.logical_bytes == 100));

    tree.prune_nodes(&[second]);
    let candidates = tree.collect_duplicate_candidates(100);
    assert_eq!(candidates.len(), 2);
    assert!(candidates.iter().any(|item| item.node_id == first));
    assert!(candidates.iter().any(|item| item.node_id == third));
}

#[test]
fn page_prunes_and_dissolves_groups_below_two_entries() {
    let (tree, _folder, first, second, third, _dataless, _hardlink, _small) = duplicate_tree();
    let mut page = duplicate_page(&tree, &[first, second, third]);
    assert_eq!(page.total_groups, 1);
    assert_eq!(page.total_duplicate_files, 3);
    assert_eq!(page.total_reclaimable_bytes, 30);

    page.prune_nodes(&[second, third]);
    assert_eq!(page.total_groups, 0);
    assert!(page.groups.is_empty());
    assert_eq!(page.total_reclaimable_bytes, 0);

    let mut page = duplicate_page(&tree, &[first, second, third]);
    page.prune_nodes(&[third]);
    assert_eq!(page.total_groups, 1);
    assert_eq!(page.total_duplicate_files, 2);
    assert_eq!(page.total_reclaimable_bytes, 10);
}

#[test]
fn guard_keeps_the_first_copy_when_all_files_are_selected() {
    let (tree, _folder, first, second, third, _dataless, _hardlink, _small) = duplicate_tree();
    let page = duplicate_page(&tree, &[first, second, third]);
    let candidates = [first, second, third]
        .into_iter()
        .map(|id| candidate(&tree, id))
        .collect::<Vec<_>>();

    let guarded = enforce_keep_one_guard(&candidates, &page.groups);
    assert_eq!(guarded.len(), 1);
    assert!(guarded.contains(&first));
}

#[test]
fn guard_skips_parent_directory_covering_the_whole_group() {
    let (tree, folder, first, second, third, _dataless, _hardlink, _small) = duplicate_tree();
    let page = duplicate_page(&tree, &[first, second, third]);
    let candidates = vec![candidate(&tree, folder)];

    let guarded = enforce_keep_one_guard(&candidates, &page.groups);
    assert_eq!(guarded, [folder].into_iter().collect());
}

#[test]
fn guard_skips_parent_and_direct_file_when_both_overlap() {
    let (tree, folder, first, second, third, _dataless, _hardlink, _small) = duplicate_tree();
    let page = duplicate_page(&tree, &[first, second, third]);
    let candidates = vec![candidate(&tree, first), candidate(&tree, folder)];

    let guarded = enforce_keep_one_guard(&candidates, &page.groups);
    assert_eq!(guarded, [first, folder].into_iter().collect());
}

#[test]
fn guard_leaves_a_group_untouched_when_one_copy_survives() {
    let (tree, _folder, first, second, third, _dataless, _hardlink, _small) = duplicate_tree();
    let page = duplicate_page(&tree, &[first, second, third]);
    let candidates = [first, second]
        .into_iter()
        .map(|id| candidate(&tree, id))
        .collect::<Vec<_>>();

    assert!(enforce_keep_one_guard(&candidates, &page.groups).is_empty());
}

#[test]
fn guard_ignores_protected_copies_when_checking_deletable_candidates() {
    let (tree, _folder, first, second, _third, _dataless, _hardlink, _small) = duplicate_tree();
    let page = duplicate_page(&tree, &[first, second]);
    let mut protected = candidate(&tree, first);
    protected.is_protected = true;

    let candidates = vec![protected, candidate(&tree, second)];
    assert!(enforce_keep_one_guard(&candidates, &page.groups).is_empty());
}

#[test]
fn group_reclaimable_bytes_subtracts_the_largest_copy() {
    let (tree, _folder, first, second, third, _dataless, _hardlink, _small) = duplicate_tree();
    let page = duplicate_page(&tree, &[first, second, third]);
    let group: &SpaceDuplicateGroup = &page.groups[0];
    assert_eq!(group.reclaimable_bytes, 30);
    assert_eq!(group.entries.len(), 3);
}
