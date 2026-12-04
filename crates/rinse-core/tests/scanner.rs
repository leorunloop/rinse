//! 扫描器：子项归类、年龄推算、目标筛选、失败降级。

use std::path::{Path, PathBuf};

use rinse_core::{
    ChildSummary, EntryKind, Panel, Risk, TargetSpec, WalkError, WalkOptions, WalkSummary, Walker,
    WalkerKind, scan,
};

struct FakeWalker {
    summary: WalkSummary,
}

impl Walker for FakeWalker {
    fn walk(&self, _root: &Path, _opts: &WalkOptions) -> Result<WalkSummary, WalkError> {
        Ok(self.summary.clone())
    }

    fn kind(&self) -> WalkerKind {
        WalkerKind::Fake
    }
}

struct FailingWalker;

impl Walker for FailingWalker {
    fn walk(&self, root: &Path, _opts: &WalkOptions) -> Result<WalkSummary, WalkError> {
        Err(WalkError::Io {
            path: root.to_path_buf(),
            source: std::io::Error::from(std::io::ErrorKind::PermissionDenied),
        })
    }

    fn kind(&self) -> WalkerKind {
        WalkerKind::Fake
    }
}

fn target(id: &str, path: &str, kind: EntryKind, panels: Vec<Panel>) -> TargetSpec {
    TargetSpec {
        id: id.into(),
        title: "测试目标".to_owned(),
        kind,
        risk: Risk::Safe,
        path: PathBuf::from(path),
        panels,
        note: "说明".to_owned(),
        risk_overrides: Vec::new(),
    }
}

fn summary_with_children(root: &str, children: Vec<ChildSummary>) -> WalkSummary {
    WalkSummary {
        root: PathBuf::from(root),
        files: children.iter().map(|c| c.files).sum(),
        dirs: children.len() as u64,
        bytes: children.iter().map(|c| c.bytes).sum(),
        oldest_unix: Some(1_700_000_000),
        newest_unix: Some(1_700_000_000),
        children,
        unreadable_dirs: 0,
        warnings: Vec::new(),
        elapsed_ms: 12,
        walker: WalkerKind::Fake,
        partial: false,
    }
}

fn child(path: &str, bytes: u64, files: u64, newest_unix: u64) -> ChildSummary {
    ChildSummary {
        path: PathBuf::from(path),
        files,
        bytes,
        oldest_unix: Some(newest_unix),
        newest_unix: Some(newest_unix),
    }
}

#[test]
fn children_become_findings_sorted_by_size() {
    let root = "/Users/alice/Library/Caches";
    let summary = summary_with_children(
        root,
        vec![
            child(
                "/Users/alice/Library/Caches/small",
                2 * 1024 * 1024,
                3,
                1_700_000_000,
            ),
            child(
                "/Users/alice/Library/Caches/big",
                9 * 1024 * 1024,
                40,
                1_700_000_000,
            ),
        ],
    );
    let walker = FakeWalker { summary };
    let targets = vec![target(
        "user-caches",
        root,
        EntryKind::Cache,
        vec![Panel::Quick],
    )];

    let outcome = scan(&targets, &walker, Panel::Quick, &WalkOptions::default());

    assert_eq!(outcome.findings.len(), 2);
    assert!(
        outcome.findings[0].path.ends_with("big"),
        "应按字节降序，最大在前"
    );
    assert_eq!(outcome.findings[0].note, "40 个文件");
    assert_eq!(outcome.stats.walker, WalkerKind::Fake);
    assert_eq!(outcome.stats.targets_scanned, 1);
    assert!(outcome.findings[0].age_days.is_some());
}

#[test]
fn root_is_reported_when_no_children() {
    let root = "/Users/alice/Library/Caches/Homebrew";
    let mut summary = WalkSummary::empty(Path::new(root), WalkerKind::Fake);
    summary.bytes = 5 * 1024 * 1024;
    summary.files = 12;
    summary.newest_unix = Some(1_700_000_000);
    let walker = FakeWalker { summary };
    let targets = vec![target(
        "homebrew-cache",
        root,
        EntryKind::Cache,
        vec![Panel::Quick],
    )];

    let outcome = scan(&targets, &walker, Panel::Quick, &WalkOptions::default());

    assert_eq!(outcome.findings.len(), 1);
    assert_eq!(outcome.findings[0].path, Path::new(root));
    assert_eq!(outcome.findings[0].bytes, 5 * 1024 * 1024);
    assert_eq!(outcome.findings[0].note, "说明");
}

#[test]
fn targets_not_in_panel_are_skipped() {
    let root = "/Users/alice/Library/Developer/Xcode/Archives";
    let summary = summary_with_children(root, vec![child(root, 9 * 1024 * 1024, 1, 1_700_000_000)]);
    let walker = FakeWalker { summary };
    // 该目标只参与 Heavy。
    let targets = vec![target(
        "xcode-archives",
        root,
        EntryKind::Archive,
        vec![Panel::Heavy],
    )];

    let outcome = scan(&targets, &walker, Panel::Quick, &WalkOptions::default());

    assert!(outcome.findings.is_empty());
    assert_eq!(outcome.stats.targets_scanned, 0);
}

#[test]
fn walker_failure_degrades_to_warning() {
    let targets = vec![target(
        "user-caches",
        "/Users/alice/Library/Caches",
        EntryKind::Cache,
        vec![Panel::Quick],
    )];

    let outcome = scan(
        &targets,
        &FailingWalker,
        Panel::Quick,
        &WalkOptions::default(),
    );

    assert!(outcome.findings.is_empty(), "失败不应产出候选项");
    assert_eq!(outcome.stats.targets_scanned, 0);
    assert_eq!(outcome.stats.warnings.len(), 1);
    assert!(
        outcome.stats.warnings[0].contains("user-caches"),
        "warning 要带目标 id：{:?}",
        outcome.stats.warnings
    );
}

#[test]
fn stable_ids_are_deterministic() {
    let root = "/Users/alice/Library/Caches";
    let summary = summary_with_children(root, vec![child(root, 4 * 1024 * 1024, 1, 1_700_000_000)]);
    let targets = vec![target(
        "user-caches",
        root,
        EntryKind::Cache,
        vec![Panel::Quick],
    )];

    let first = scan(
        &targets,
        &FakeWalker {
            summary: summary.clone(),
        },
        Panel::Quick,
        &WalkOptions::default(),
    );
    let second = scan(
        &targets,
        &FakeWalker { summary },
        Panel::Quick,
        &WalkOptions::default(),
    );

    assert_eq!(first.findings[0].id, second.findings[0].id);
    assert!(
        first.findings[0].id.starts_with("user-caches-"),
        "id 应可读并带目标前缀：{}",
        first.findings[0].id
    );
}

#[test]
fn time_budget_is_global_and_marks_partial() {
    // 预算 0 秒：一个目标都不该扫，且必须标记为不完整。
    let root = "/Users/alice/Library/Caches";
    let summary = summary_with_children(root, vec![child(root, 4 * 1024 * 1024, 1, 1_700_000_000)]);
    let walker = FakeWalker { summary };
    let targets = vec![target(
        "user-caches",
        root,
        EntryKind::Cache,
        vec![Panel::Quick],
    )];
    let opts = WalkOptions {
        max_depth: None,
        max_seconds: Some(0),
        progress: false,
    };

    let outcome = scan(&targets, &walker, Panel::Quick, &opts);

    assert!(outcome.stats.partial, "预算用尽必须标记 partial");
    assert_eq!(
        outcome.stats.targets_scanned, 0,
        "没有剩余预算时不应再遍历目标"
    );
    assert!(
        outcome
            .stats
            .warnings
            .iter()
            .any(|w| w.contains("时间预算")),
        "应说明为何不完整：{:?}",
        outcome.stats.warnings
    );
}
