//! 真实目录的遍历耗时自测：`FastWalker`（`getattrlistbulk`）对比 `PortableWalker`（walkdir）。
//!
//! 用法：
//!
//! ```text
//! # 默认扫 ~/Library/Caches，两个 walker 都跑并对照文件数/目录数/字节数
//! cargo run -p rinse-macos --release --example timing
//!
//! # 指定目录
//! cargo run -p rinse-macos --release --example timing -- /path/to/dir
//!
//! # 只跑快实现（省时间）
//! cargo run -p rinse-macos --release --example timing -- --fast-only
//! ```
//!
//! 注意：`PortableWalker` 每个条目一次 `lstat`，在几十万文件的目录上会明显慢于快实现，
//! 这正是它只作为 oracle / `--walker portable` 的原因。

#![expect(
    clippy::print_stdout,
    clippy::print_stderr,
    reason = "诊断程序的产出就是打印到终端的对照表"
)]

use std::path::PathBuf;
use std::time::Instant;

use rinse_core::{WalkOptions, WalkSummary, Walker};
use rinse_macos::{FastWalker, PortableWalker, paths};

fn main() {
    let mut root: Option<PathBuf> = None;
    let mut fast_only = false;
    for arg in std::env::args().skip(1) {
        match arg.as_str() {
            "--fast-only" => fast_only = true,
            _ => root = Some(PathBuf::from(arg)),
        }
    }
    let root = root.unwrap_or_else(|| paths::home().join("Library/Caches"));
    if !root.is_dir() {
        eprintln!("目标目录不存在或不可读：{}", root.display());
        std::process::exit(1);
    }

    let opts = WalkOptions::default();
    println!("target: {}", root.display());
    println!(
        "{:>8}  {:>10}  {:>8}  {:>14}  {:>12}  {:>8}  {:>10}",
        "walker", "files", "dirs", "bytes", "elapsed_ms", "partial", "unreadable"
    );

    let started = Instant::now();
    let fast = run("fast", &FastWalker, &root, &opts);
    let fast_wall = started.elapsed();

    if fast_only {
        return;
    }

    let started = Instant::now();
    let portable = run("portable", &PortableWalker, &root, &opts);
    let portable_wall = started.elapsed();

    println!(
        "wall: fast={}ms portable={}ms",
        fast_wall.as_millis(),
        portable_wall.as_millis()
    );
    compare(fast.as_ref(), portable.as_ref());
}

fn run(
    name: &str,
    walker: &dyn Walker,
    root: &std::path::Path,
    opts: &WalkOptions,
) -> Option<WalkSummary> {
    match walker.walk(root, opts) {
        Ok(summary) => {
            println!(
                "{:>8}  {:>10}  {:>8}  {:>14}  {:>12}  {:>8}  {:>10}",
                name,
                summary.files,
                summary.dirs,
                summary.bytes,
                summary.elapsed_ms,
                summary.partial,
                summary.unreadable_dirs
            );
            Some(summary)
        }
        Err(err) => {
            eprintln!("{name} 失败：{err}");
            None
        }
    }
}

fn compare(fast: Option<&WalkSummary>, portable: Option<&WalkSummary>) {
    let (Some(fast), Some(portable)) = (fast, portable) else {
        println!("一致性：跳过一个 walker 失败的结果");
        return;
    };
    let same =
        fast.files == portable.files && fast.dirs == portable.dirs && fast.bytes == portable.bytes;
    println!(
        "一致性：files/dirs/bytes {}（fast: {} / {} / {}；portable: {} / {} / {}）",
        if same { "一致 ✓" } else { "不一致 ✗" },
        fast.files,
        fast.dirs,
        fast.bytes,
        portable.files,
        portable.dirs,
        portable.bytes
    );
    if same {
        let fast_speedup = portable.elapsed_ms as f64 / fast.elapsed_ms.max(1) as f64;
        println!("加速比：{fast_speedup:.1}x（按 walker 自报 elapsed_ms）");
    }
}
