use super::*;

/// `/private` 别名必须补回：内核报告的 fd 路径是真实路径，
/// 而扫描结果用的是符号链接形式。这条曾经导致整个护栏静默失效。
#[test]
fn canonical_prefix_resolves_system_aliases() {
    assert_eq!(
        canonical_prefix(Path::new("/var/folders/x/busy.bin")),
        PathBuf::from("/private/var/folders/x/busy.bin")
    );
    assert_eq!(
        canonical_prefix(Path::new("/tmp/a")),
        PathBuf::from("/private/tmp/a")
    );
    // 用户目录保持原样，不受影响。
    assert_eq!(
        canonical_prefix(Path::new("/Users/alice/Library/Caches/Google")),
        PathBuf::from("/Users/alice/Library/Caches/Google")
    );
}

/// 结构体布局必须与内核 ABI 严格一致。
///
/// 这两个数字不是「随手记下来的」：`vip_path` 的偏移曾被我算成 192（多算了 16 字节），
/// 导致路径从字符串中间开始读，护栏静默失效。用 `offset_of!` 把它钉死，
/// 任何字段增删都会在这里立刻炸出来，而不是变成运行时的静默错误。
#[test]
fn vnode_info_path_layout_matches_kernel_abi() {
    assert_eq!(
        std::mem::offset_of!(VnodeInfoPath, vip_path),
        176,
        "vip_path 偏移应为 24（proc_fileinfo）+ 152（vnode_info）"
    );
    assert_eq!(
        std::mem::size_of::<VnodeInfoPath>(),
        1200,
        "整块结构应为 176 + 1024，与 PROC_PIDFDVNODEPATHINFO_SIZE 一致"
    );
}

/// 快照查询绝不能因为「进程开着 `/` 或 `/var`」就判定目标被占用。
///
/// 这条是回归护栏：快照版第一次实现时用 `ancestors()` 向上遍历，
/// 结果临时目录里的每个目标都命中二十几个进程，清理变成「什么都清不掉」。
#[test]
fn snapshot_ignores_ancestor_holders() {
    let holders = vec![
        (PathBuf::from("/"), vec!["launchd".to_owned()]),
        (PathBuf::from("/private/var"), vec!["Finder".to_owned()]),
        (
            PathBuf::from("/private/var/folders/x/Caches/Google/data.bin"),
            vec!["Google Chrome".to_owned()],
        ),
    ];
    let snapshot = LibprocUsageSnapshot { holders };

    // 目标自身之下有持有者：命中。
    let hit = snapshot
        .processes_using(Path::new("/var/folders/x/Caches/Google"))
        .expect("查询应成功");
    assert_eq!(hit, vec!["Google Chrome".to_owned()]);

    // 兄弟目录：不命中，且绝不因为开着 `/var` 而误报。
    let miss = snapshot
        .processes_using(Path::new("/var/folders/x/Caches/Codex"))
        .expect("查询应成功");
    assert!(miss.is_empty(), "不该命中祖先目录的持有者：{miss:?}");
}

/// 二分 + 前缀区间只能命中「目标自身或目标之下」，不能把同前缀的兄弟误算进来。
///
/// 表里刻意放了 `/a/b-c` 与 `/a/b.c`：它们按字节序排在 `/a/b/` 之前，
/// 若「第一个不命中就 break」，真正的子路径 `/a/b/c` 会被整段漏掉。
#[test]
fn snapshot_prefix_range_has_no_false_positive() {
    let holders = vec![
        (PathBuf::from("/a/b"), vec!["exact".to_owned()]),
        (PathBuf::from("/a/b-c"), vec!["dash".to_owned()]),
        (PathBuf::from("/a/b.c"), vec!["dot".to_owned()]),
        (PathBuf::from("/a/b/c"), vec!["child".to_owned()]),
        (PathBuf::from("/a/b2"), vec!["lookalike".to_owned()]),
        (PathBuf::from("/a/bb"), vec!["sibling".to_owned()]),
    ];
    let snapshot = LibprocUsageSnapshot { holders };

    // 目标自身与真子路径都命中，按进程名排序；同前缀兄弟绝不能混进来。
    let hit = snapshot
        .processes_using(Path::new("/a/b"))
        .expect("查询应成功");
    assert_eq!(hit, vec!["child".to_owned(), "exact".to_owned()]);

    // 子路径只命中它自己那一段。
    let child = snapshot
        .processes_using(Path::new("/a/b/c"))
        .expect("查询应成功");
    assert_eq!(child, vec!["child".to_owned()]);

    // 不在表里的更深路径在区间之外：查到越过上界就停。
    let deeper = snapshot
        .processes_using(Path::new("/a/b/c/d"))
        .expect("查询应成功");
    assert!(deeper.is_empty(), "不该越界命中：{deeper:?}");
}

/// 只有「目标本身或目标之下」才算命中。
///
/// 反方向（进程持有祖先目录）绝不能算：几乎每个进程都开着 `/` 与 `/private`，
/// 算进来会让每一条都被判成占用，护栏直接失效。
#[test]
fn touches_ignores_ancestor_directories() {
    let target = Path::new("/private/var/cache/Google");
    assert!(touches(target, Path::new("/private/var/cache/Google")));
    assert!(touches(
        target,
        Path::new("/private/var/cache/Google/Cache/a.bin")
    ));
    assert!(!touches(target, Path::new("/private/var")));
    assert!(!touches(target, Path::new("/")));
    assert!(!touches(target, Path::new("/private/var/cache/Codex")));
}
