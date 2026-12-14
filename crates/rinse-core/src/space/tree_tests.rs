use std::path::PathBuf;

use super::{NONE, SpaceTree};
use crate::space::model::{SpaceNodeKind, SpaceTagFlags};

fn tree() -> SpaceTree {
    let home = PathBuf::from("/Users/alice");
    let mut tree = SpaceTree::new(home.clone(), home);
    let parent = tree
        .insert_child(
            0,
            "Archive",
            SpaceNodeKind::Dir,
            0,
            0,
            0,
            SpaceTagFlags::empty(),
        )
        .expect("插入父目录");
    tree.insert_child(
        parent,
        "big.bin",
        SpaceNodeKind::File,
        120,
        120,
        0,
        SpaceTagFlags::empty(),
    )
    .expect("插入子文件");
    tree.insert_child(
        0,
        "Library",
        SpaceNodeKind::Dir,
        80,
        80,
        0,
        SpaceTagFlags::PROTECTED,
    )
    .expect("插入受保护目录");
    tree.insert_child(
        0,
        "Cloud",
        SpaceNodeKind::File,
        40,
        40,
        0,
        SpaceTagFlags::DATALESS,
    )
    .expect("插入云端占位");
    tree
}

#[test]
fn resolve_keeps_only_top_level_and_rechecks_protected_and_dataless() {
    let tree = tree();
    let candidates = tree.resolve_apply_candidates(&[1, 2, 3, 4, 4]);

    assert_eq!(candidates.len(), 3);
    assert_eq!(candidates[0].node_id, 1);
    assert_eq!(candidates[0].alloc_bytes, 0);
    assert!(!candidates[0].is_protected);
    assert_eq!(candidates[1].node_id, 3);
    assert!(candidates[1].is_protected);
    assert_eq!(candidates[2].node_id, 4);
    assert!(candidates[2].is_dataless);
}

#[test]
fn prune_detaches_subtree_and_subtracts_aggregate_once() {
    let mut tree = tree();
    tree.nodes[0].alloc_bytes = 240;
    tree.nodes[1].alloc_bytes = 120;
    tree.nodes[1].logical_bytes = 120;
    tree.nodes[1].item_count = 1;

    let pruned = tree.prune_nodes(&[1, 2]);

    assert_eq!(pruned, 1);
    assert_eq!(tree.node(1).expect("父节点仍在内存").parent, NONE);
    assert_eq!(tree.node(2).expect("子节点仍在内存").parent, NONE);
    assert_eq!(tree.node(0).expect("根节点").alloc_bytes, 120);
    assert_eq!(tree.node(0).expect("根节点").item_count, 0);
}
