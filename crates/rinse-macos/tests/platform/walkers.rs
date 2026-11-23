//! 快/慢两个遍历器的对照：同一份 fixture 上逐项一致，边界语义相同。

use std::fs;
use std::os::unix::fs::symlink;

use rinse_core::{WalkOptions, Walker, WalkerKind};
use rinse_macos::{FastWalker, PortableWalker};
use rinse_testkit::{FixtureHome, write_bytes};

use crate::support::walk;

/// 两个实现，快的在前。
fn both_walkers() -> [&'static dyn Walker; 2] {
    [&FastWalker, &PortableWalker]
}

#[test]
fn walkers_agree_on_fixture_with_nesting_links_and_empty_dirs() {
    let sandbox = FixtureHome::empty();
    let root = sandbox.path().join("tree");
    write_bytes(&root.join("dir_a/one.bin"), 100);
    write_bytes(&root.join("dir_a/nested/two.bin"), 200);
    write_bytes(&root.join("dir_b/three.bin"), 300);
    fs::create_dir_all(root.join("empty_dir")).expect("空目录");
    write_bytes(&root.join("plain.bin"), 50);
    write_bytes(&root.join("hard1.bin"), 10);
    fs::hard_link(root.join("hard1.bin"), root.join("hard2.bin")).expect("硬链接");
    symlink("plain.bin", root.join("link_to_plain")).expect("符号链接");
    symlink("dir_a", root.join("link_to_dir")).expect("符号链接");

    let opts = WalkOptions::default();
    let fast = walk(&FastWalker, &root, &opts);
    let portable = walk(&PortableWalker, &root, &opts);

    // 5 个普通文件：one / two / three / plain / hard（硬链接只算一份）。
    assert_eq!(fast.files, 5, "fast 文件数");
    assert_eq!(fast.bytes, 100 + 200 + 300 + 50 + 10, "fast 字节数");
    assert_eq!(
        fast.dirs, 4,
        "fast 目录数：dir_a / nested / dir_b / empty_dir"
    );

    assert_eq!(fast.files, portable.files, "文件数应一致");
    assert_eq!(fast.bytes, portable.bytes, "字节数应一致");
    assert_eq!(fast.dirs, portable.dirs, "目录数应一致");
    assert_eq!(fast.walker, WalkerKind::Fast);
    assert_eq!(portable.walker, WalkerKind::Portable);
    assert!(!fast.partial);
    assert!(!portable.partial);

    // 修改时间口径一致（快实现从 ATTR_CMN_MODTIME 取，慢实现从 metadata 取）。
    assert!(fast.oldest_unix.is_some(), "应记录最早修改时间");
    assert_eq!(fast.oldest_unix, portable.oldest_unix);
    assert_eq!(fast.newest_unix, portable.newest_unix);

    // children 排序且路径集合一致；符号链接不产出 child。
    let fast_paths: Vec<_> = fast.children.iter().map(|child| &child.path).collect();
    let portable_paths: Vec<_> = portable.children.iter().map(|child| &child.path).collect();
    assert_eq!(fast_paths, portable_paths, "children 路径应一致");
    assert!(fast_paths.is_sorted(), "children 必须按路径排序");
    assert!(
        !fast_paths
            .iter()
            .any(|path| path.file_name().is_some_and(|name| name == "link_to_dir")),
        "符号链接不应出现在 children 里"
    );
    let child_bytes: u64 = fast.children.iter().map(|child| child.bytes).sum();
    assert_eq!(child_bytes, fast.bytes, "children 字节之和应等于总量");
}

#[test]
fn symlinks_are_never_followed() {
    let outside = FixtureHome::empty();
    write_bytes(&outside.path().join("big.bin"), 1_000_000);

    let sandbox = FixtureHome::empty();
    let root = sandbox.path().join("root");
    write_bytes(&root.join("inner.txt"), 42);
    symlink(outside.path(), root.join("outside_dir_link")).expect("目录符号链接");
    symlink(outside.path().join("big.bin"), root.join("big_file_link")).expect("文件符号链接");

    for walker in both_walkers() {
        let summary = walk(walker, &root, &WalkOptions::default());
        assert_eq!(summary.files, 1, "只应计入普通文件");
        assert_eq!(summary.bytes, 42, "符号链接目标不计字节");
        assert_eq!(summary.dirs, 0);
        assert_eq!(summary.children.len(), 1, "只有 inner.txt 一个 child");
    }
}

#[test]
fn hardlinks_are_counted_exactly_once() {
    let sandbox = FixtureHome::empty();
    let root = sandbox.path().join("root");
    let first = root.join("h1.bin");
    write_bytes(&first, 1024);
    fs::hard_link(&first, root.join("h2.bin")).expect("硬链接 2");
    fs::hard_link(&first, root.join("h3.bin")).expect("硬链接 3");
    write_bytes(&root.join("other.bin"), 512);

    for walker in both_walkers() {
        let summary = walk(walker, &root, &WalkOptions::default());
        assert_eq!(summary.files, 2, "三份硬链接 + 一个普通文件 → 2 个文件");
        assert_eq!(summary.bytes, 1024 + 512, "硬链接数据只计一次");
        assert_eq!(
            summary.children.len(),
            4,
            "每个名字各有一条 child，重复的那些数值为 0"
        );
        let child_bytes: u64 = summary.children.iter().map(|child| child.bytes).sum();
        assert_eq!(child_bytes, summary.bytes);
    }
}

#[test]
fn missing_root_returns_empty_summary_without_error() {
    let sandbox = FixtureHome::empty();
    let missing = sandbox.path().join("does-not-exist");

    for walker in both_walkers() {
        let summary = walk(walker, &missing, &WalkOptions::default());
        assert_eq!(summary.files, 0);
        assert_eq!(summary.dirs, 0);
        assert_eq!(summary.bytes, 0);
        assert!(summary.children.is_empty());
        assert_eq!(summary.root, missing);
        assert!(!summary.partial);
        assert_eq!(summary.walker, walker.kind());
    }
}

#[test]
fn file_root_is_reported_as_a_single_file() {
    let sandbox = FixtureHome::empty();
    let file = sandbox.write_file("lonely.bin", 77);

    for walker in both_walkers() {
        let summary = walk(walker, &file, &WalkOptions::default());
        assert_eq!(summary.files, 1);
        assert_eq!(summary.dirs, 0);
        assert_eq!(summary.bytes, 77);
        assert!(summary.children.is_empty());
        assert!(summary.newest_unix.is_some(), "单文件也要带修改时间");
    }
}

#[test]
fn max_depth_matches_walkdir_semantics() {
    let sandbox = FixtureHome::empty();
    let root = sandbox.path().join("root");
    write_bytes(&root.join("a.txt"), 10);
    write_bytes(&root.join("sub/b.txt"), 20);
    write_bytes(&root.join("sub/deep/c.txt"), 30);

    // (max_depth, files, dirs, bytes)
    let expected = [
        (0_usize, 0_u64, 0_u64, 0_u64),
        (1, 1, 1, 10),
        (2, 2, 2, 30),
        (3, 3, 2, 60),
    ];
    for (max_depth, files, dirs, bytes) in expected {
        let opts = WalkOptions {
            max_depth: Some(max_depth),
            ..WalkOptions::default()
        };
        for walker in both_walkers() {
            let summary = walk(walker, &root, &opts);
            let who = walker.kind();
            assert_eq!(summary.files, files, "max_depth={max_depth} {who:?} 文件数");
            assert_eq!(summary.dirs, dirs, "max_depth={max_depth} {who:?} 目录数");
            assert_eq!(summary.bytes, bytes, "max_depth={max_depth} {who:?} 字节数");
        }
    }
}

#[test]
fn max_seconds_zero_finishes_gracefully_with_partial_flag() {
    let sandbox = FixtureHome::empty();
    let root = sandbox.path().join("root");
    write_bytes(&root.join("a.bin"), 10);
    write_bytes(&root.join("sub/b.bin"), 20);

    let opts = WalkOptions {
        max_seconds: Some(0),
        ..WalkOptions::default()
    };
    for walker in both_walkers() {
        let summary = walk(walker, &root, &opts);
        assert!(summary.partial, "时间预算到点必须置 partial=true");
        assert!(summary.elapsed_ms < 5_000, "时间预算到点应立即收尾");
    }
}
