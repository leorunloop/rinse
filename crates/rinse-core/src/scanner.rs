//! 扫描：目标表 + 遍历器 → 候选项列表。

use std::path::Path;

use crate::model::{Finding, Panel, ScanStats, TargetId, unix_now};
use crate::traits::{TargetSpec, WalkOptions, WalkSummary, Walker};

/// 单个目标最多保留多少条子项候选，避免输出爆炸。
pub const MAX_CHILDREN_PER_TARGET: usize = 500;

/// 扫描结果：候选项 + 总体统计。
#[derive(Debug, Clone)]
pub struct ScanOutcome {
    pub findings: Vec<Finding>,
    pub stats: ScanStats,
}

/// 扫描所有参与 `panel` 的目标。
///
/// 单个目标失败只记 warning，不中断整次扫描——清理工具最常见的失败是权限不足，
/// 不该让一个目录把整份报告废掉。
pub fn scan(
    targets: &[TargetSpec],
    walker: &dyn Walker,
    panel: Panel,
    opts: &WalkOptions,
) -> ScanOutcome {
    let now = unix_now();
    let started = std::time::Instant::now();
    let budget = opts.max_seconds;
    let mut findings = Vec::new();
    let mut warnings = Vec::new();
    let mut targets_scanned = 0_u64;
    let mut files = 0_u64;
    let mut dirs = 0_u64;
    let mut bytes = 0_u64;
    let mut elapsed_ms = 0_u64;
    let mut unreadable_dirs = 0_u64;
    let mut partial = false;
    let mut walker_kind = walker.kind();

    for target in targets.iter().filter(|t| t.participates(panel)) {
        // `max_seconds` 是**整次扫描**的总预算，不是每个目标各给一份：
        // 这里按已用时间递减分配，用尽即收尾并把结果标记为不完整。
        let mut target_opts = opts.clone();
        if let Some(budget) = budget {
            let used = started.elapsed().as_secs();
            if used >= budget {
                partial = true;
                warnings.push(format!(
                    "时间预算 {budget}s 已用尽：剩余目标未扫描，结果按「至少」口径展示"
                ));
                break;
            }
            target_opts.max_seconds = Some(budget - used);
        }

        match walker.walk(&target.path, &target_opts) {
            Ok(summary) => {
                targets_scanned += 1;
                walker_kind = summary.walker;
                files += summary.files;
                dirs += summary.dirs;
                bytes += summary.bytes;
                elapsed_ms += summary.elapsed_ms;
                unreadable_dirs += summary.unreadable_dirs;
                partial |= summary.partial;
                for warning in &summary.warnings {
                    warnings.push(format!("{}：{warning}", target.id));
                }
                push_findings(&mut findings, target, &summary, now, &mut warnings);
            }
            Err(err) => warnings.push(format!("{}：{err}", target.id)),
        }
    }

    let stats = ScanStats {
        targets_scanned,
        files,
        dirs,
        bytes,
        elapsed_ms,
        walker: walker_kind,
        partial,
        unreadable_dirs,
        warnings,
    };
    ScanOutcome { findings, stats }
}

fn push_findings(
    findings: &mut Vec<Finding>,
    target: &TargetSpec,
    summary: &WalkSummary,
    now: u64,
    warnings: &mut Vec<String>,
) {
    if summary.children.is_empty() {
        // 目标本身就是一个可清理项（例如只有一个 Homebrew 缓存目录）。
        if summary.bytes > 0 {
            findings.push(make_finding(
                target,
                &summary.root,
                summary.bytes,
                summary.newest_unix,
                summary.files,
                now,
            ));
        }
        return;
    }

    let mut children = summary.children.clone();
    children.sort_by_key(|child| std::cmp::Reverse(child.bytes));
    if children.len() > MAX_CHILDREN_PER_TARGET {
        warnings.push(format!(
            "{}：子项 {} 个，仅保留最大的 {} 项",
            target.id,
            children.len(),
            MAX_CHILDREN_PER_TARGET
        ));
        children.truncate(MAX_CHILDREN_PER_TARGET);
    }

    for child in children {
        if child.bytes == 0 {
            continue;
        }
        findings.push(make_finding(
            target,
            &child.path,
            child.bytes,
            child.newest_unix,
            child.files,
            now,
        ));
    }
}

fn make_finding(
    target: &TargetSpec,
    path: &Path,
    bytes: u64,
    newest_unix: Option<u64>,
    files: u64,
    now: u64,
) -> Finding {
    let age_days = newest_unix.map(|t| now.saturating_sub(t) / 86_400);
    let note = if path == target.path.as_path() {
        target.note.clone()
    } else {
        format!("{files} 个文件")
    };
    Finding {
        id: stable_id(&target.id, path),
        target: target.id.clone(),
        path: path.to_path_buf(),
        kind: target.kind,
        bytes,
        risk: target.risk,
        age_days,
        note,
    }
}

/// 由 target id 与路径内容哈希得到稳定、可复现的候选 id。
///
/// 用 FNV-1a 而非 `DefaultHasher`，保证跨版本、跨进程一致（M2 的 journal 依赖这一点）。
fn stable_id(target: &TargetId, path: &Path) -> String {
    let bytes = path.as_os_str().as_encoded_bytes();
    let mut hash = 0xcbf2_9ce4_8422_2325_u64;
    for byte in target.as_str().as_bytes().iter().chain(bytes.iter()) {
        hash ^= u64::from(*byte);
        hash = hash.wrapping_mul(0x0000_0100_0000_01b3);
    }
    format!("{}-{hash:016x}", target.as_str())
}
