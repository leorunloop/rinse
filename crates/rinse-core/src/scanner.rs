//! 扫描：目标表 + 遍历器 → 候选项列表。

use std::path::Path;
use std::time::Instant;

use crate::model::{Finding, Panel, ScanStats, TargetId, unix_now};
use crate::traits::{ChildSummary, TargetSpec, WalkOptions, WalkSummary, Walker};

/// 单个目标最多保留多少条子项候选，避免输出爆炸。
pub const MAX_CHILDREN_PER_TARGET: usize = 500;

/// `age_days` 的换算基数。
const SECONDS_PER_DAY: u64 = 86_400;

/// 扫描结果：候选项 + 总体统计。
#[derive(Debug, Clone)]
pub struct ScanOutcome {
    /// 全部候选项，按目标表顺序分组，组内按字节数降序。
    pub findings: Vec<Finding>,
    /// 各目标累加的统计与告警。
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
    let started = Instant::now();
    let mut findings = Vec::new();
    let mut stats = ScanStats {
        targets_scanned: 0,
        files: 0,
        dirs: 0,
        bytes: 0,
        elapsed_ms: 0,
        walker: walker.kind(),
        partial: false,
        unreadable_dirs: 0,
        warnings: Vec::new(),
    };

    for target in targets.iter().filter(|target| target.participates(panel)) {
        // `max_seconds` 是**整次扫描**的总预算，不是每个目标各给一份：
        // 这里按已用时间递减分配，用尽即收尾并把结果标记为不完整。
        let mut target_opts = opts.clone();
        if let Some(budget) = opts.max_seconds {
            let used = started.elapsed().as_secs();
            if used >= budget {
                stats.partial = true;
                stats.warnings.push(format!(
                    "时间预算 {budget}s 已用尽：剩余目标未扫描，结果按「至少」口径展示"
                ));
                break;
            }
            target_opts.max_seconds = Some(budget - used);
        }

        match walker.walk(&target.path, &target_opts) {
            Ok(summary) => {
                add_walk_totals(&mut stats, target, &summary);
                push_findings(&mut findings, target, &summary, now, &mut stats.warnings);
            }
            Err(err) => stats.warnings.push(format!("{}：{err}", target.id)),
        }
    }

    ScanOutcome { findings, stats }
}

/// 把一个目标的遍历结果累加进总体统计；告警加上目标 id 前缀。
fn add_walk_totals(stats: &mut ScanStats, target: &TargetSpec, summary: &WalkSummary) {
    stats.targets_scanned = stats.targets_scanned.saturating_add(1);
    stats.walker = summary.walker;
    stats.files = stats.files.saturating_add(summary.files);
    stats.dirs = stats.dirs.saturating_add(summary.dirs);
    stats.bytes = stats.bytes.saturating_add(summary.bytes);
    stats.elapsed_ms = stats.elapsed_ms.saturating_add(summary.elapsed_ms);
    stats.unreadable_dirs = stats
        .unreadable_dirs
        .saturating_add(summary.unreadable_dirs);
    stats.partial |= summary.partial;
    stats.warnings.extend(
        summary
            .warnings
            .iter()
            .map(|warning| format!("{}：{warning}", target.id)),
    );
}

/// 把一个目标的遍历结果变成候选项：有一级子项时每个子项一条，否则目标根自身一条。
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
            findings.push(make_finding(target, &root_as_item(summary), now));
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
        findings.push(make_finding(target, &child, now));
    }
}

/// 把整个目标折成一条子项：目标下没有可单列的子项时，根自身就是候选。
fn root_as_item(summary: &WalkSummary) -> ChildSummary {
    ChildSummary {
        path: summary.root.clone(),
        files: summary.files,
        bytes: summary.bytes,
        oldest_unix: summary.oldest_unix,
        newest_unix: summary.newest_unix,
    }
}

fn make_finding(target: &TargetSpec, item: &ChildSummary, now: u64) -> Finding {
    // 风险按「相对目标根的子路径」精化：同一目标的子项可能是两种风险。
    let relative = item
        .path
        .strip_prefix(&target.path)
        .unwrap_or(Path::new(""));
    let age_days = item
        .newest_unix
        .map(|modified| now.saturating_sub(modified) / SECONDS_PER_DAY);
    let note = if item.path == target.path {
        target.note.clone()
    } else {
        format!("{} 个文件", item.files)
    };
    Finding {
        id: stable_id(&target.id, &item.path),
        target: target.id.clone(),
        path: item.path.clone(),
        kind: target.kind,
        bytes: item.bytes,
        risk: target.risk_for(relative),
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
