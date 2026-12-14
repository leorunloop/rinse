//! 真实临时文件上的三级查重漏斗测试。

#![expect(
    clippy::expect_used,
    reason = "测试夹具失败意味着前提不成立，直接 panic 并说明位置"
)]

use std::fs;
use std::os::unix::fs::symlink;
use std::path::Path;
use std::sync::atomic::AtomicBool;

use rinse_core::space::{SpaceDuplicateCandidate, SpaceDuplicateStage};
use rinse_macos::find_space_duplicates;
use rinse_testkit::FixtureHome;

fn candidate(node_id: u32, path: &Path) -> SpaceDuplicateCandidate {
    let metadata = fs::metadata(path).expect("读取元数据");
    SpaceDuplicateCandidate {
        node_id,
        path: path.to_path_buf(),
        logical_bytes: metadata.len(),
        alloc_bytes: metadata.len(),
    }
}

fn write(path: &Path, bytes: &[u8]) {
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent).expect("创建目录");
    }
    fs::write(path, bytes).expect("写文件");
}

#[test]
fn finds_identical_files_and_rejects_partial_and_symlink_matches() {
    let home = FixtureHome::empty();
    let base = home.path();
    let same_a = base.join("a.bin");
    let same_b = base.join("b.bin");
    write(&same_a, &vec![b'a'; 16 * 1024]);
    write(&same_b, &vec![b'a'; 16 * 1024]);

    let head_a = base.join("head-a.bin");
    let head_b = base.join("head-b.bin");
    let mut first = vec![b'h'; 16 * 1024];
    first[8192] = b'x';
    let mut second = vec![b'h'; 16 * 1024];
    second[8192] = b'y';
    write(&head_a, &first);
    write(&head_b, &second);

    let link = base.join("link.bin");
    symlink(&same_a, &link).expect("创建符号链接");
    let hard = base.join("hard.bin");
    fs::hard_link(&same_a, &hard).expect("创建硬链接");

    let candidates = vec![
        candidate(1, &same_a),
        candidate(2, &same_b),
        candidate(3, &head_a),
        candidate(4, &head_b),
        candidate(5, &link),
        candidate(6, &hard),
    ];
    let cancel = AtomicBool::new(false);
    let output = find_space_duplicates(&candidates, &cancel, &mut |_| {});

    assert!(!output.cancelled);
    assert_eq!(output.groups.len(), 1);
    assert_eq!(output.groups[0].node_ids.len(), 2);
    assert!(output.groups[0].node_ids.contains(&2));
}

#[test]
fn cancellation_stops_before_returning_partial_groups() {
    let home = FixtureHome::empty();
    let path = home.path().join("large.bin");
    write(&path, &vec![b'z'; 64 * 1024]);
    let candidates = [candidate(1, &path)];
    let cancel = AtomicBool::new(true);
    let output = find_space_duplicates(&candidates, &cancel, &mut |_| {});
    assert!(output.cancelled);
    assert!(output.groups.is_empty());
}

#[test]
fn stage_two_reports_only_sampled_bytes() {
    let home = FixtureHome::empty();
    let base = home.path();
    let first = base.join("first.bin");
    let second = base.join("second.bin");
    write(&first, &vec![b'q'; 16 * 1024]);
    write(&second, &vec![b'r'; 16 * 1024]);
    let candidates = [candidate(1, &first), candidate(2, &second)];
    let cancel = AtomicBool::new(false);
    let mut progress = Vec::new();

    let output = find_space_duplicates(&candidates, &cancel, &mut |value| {
        progress.push(value);
    });

    assert!(!output.cancelled);
    assert!(output.groups.is_empty());
    let partial = progress
        .iter()
        .rfind(|value| value.stage == SpaceDuplicateStage::PartialHashing)
        .expect("应上报局部哈希阶段");
    assert_eq!(partial.hashed_files, 2);
    assert_eq!(partial.bytes_hashed, 2 * 8192);
    assert!(partial.bytes_hashed < 2 * 16 * 1024);
    assert!(
        !progress
            .iter()
            .any(|value| value.stage == SpaceDuplicateStage::FullHashing)
    );
}
