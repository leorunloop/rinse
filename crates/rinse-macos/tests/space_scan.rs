//! 空间扫描的集成测试：硬链接、Bundle 原子化与 `.icloud` 占位。

use std::sync::atomic::AtomicBool;

use rinse_core::space::{SpaceNodeKind, SpaceScanProgress, SpaceScanScope, SpaceTagFlags};
use rinse_macos::scan_space;
use rinse_testkit::FixtureHome;

#[test]
fn hardlinks_are_counted_once_and_bundles_stay_atomic() {
    let home = FixtureHome::empty();
    let original = home.write_file("Downloads/large.bin", 1_048_576);
    let duplicate = home.path().join("Downloads/large-copy.bin");
    std::fs::hard_link(&original, &duplicate).expect("创建硬链接");
    home.create_dir("Pictures/Album.photoslibrary/Originals");
    home.write_file("Pictures/Album.photoslibrary/Originals/photo.jpg", 524_288);

    let cancel = AtomicBool::new(false);
    let mut progress = |_progress: SpaceScanProgress| {};
    let output =
        scan_space(&SpaceScanScope::Home, home.path(), &cancel, &mut progress).expect("扫描成功");

    let files: Vec<_> = output
        .tree
        .nodes()
        .iter()
        .filter(|node| node.kind == SpaceNodeKind::File)
        .collect();
    assert_eq!(files.len(), 2);
    assert!(files.iter().any(|node| node.alloc_bytes > 0));
    assert!(
        files
            .iter()
            .any(|node| node.tags.contains(SpaceTagFlags::HARDLINK_DUP))
    );

    let bundle = output
        .tree
        .nodes()
        .iter()
        .find(|node| node.kind == SpaceNodeKind::Bundle)
        .expect("Bundle 节点");
    assert!(bundle.alloc_bytes >= 524_288);
    assert!(
        !output
            .tree
            .nodes()
            .iter()
            .any(|node| node.parent == bundle.id)
    );
}

#[test]
fn icloud_placeholder_has_zero_physical_bytes() {
    let home = FixtureHome::empty();
    home.write_file("Documents/report.pdf.icloud", 4096);
    let cancel = AtomicBool::new(false);
    let mut progress = |_progress: SpaceScanProgress| {};
    let output =
        scan_space(&SpaceScanScope::Home, home.path(), &cancel, &mut progress).expect("扫描成功");
    let documents = output
        .tree
        .list_children(0, rinse_core::space::SpaceSortBy::NameAsc, 20)
        .expect("根列表")
        .entries
        .into_iter()
        .find(|entry| entry.name == "Documents")
        .expect("Documents");
    assert_eq!(documents.alloc_bytes, 0);
    let children = output
        .tree
        .list_children(documents.id, rinse_core::space::SpaceSortBy::NameAsc, 20)
        .expect("Documents 列表");
    assert_eq!(children.entries[0].alloc_bytes, 0);
    assert!(children.entries[0].tags.contains(SpaceTagFlags::DATALESS));
}
