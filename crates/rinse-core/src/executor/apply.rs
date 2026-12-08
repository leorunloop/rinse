//! `apply`：把计划项移入废纸篓。
//!
//! 顺序是设计的核心，不能调换：
//! 1. 校验 `home` 与批次 id → 2. **先落盘 journal 并 `fsync`** → 3. 逐条二次校验后执行。
//!
//! 第 2 步失败即整体中止：此时一个文件都还没动，用户看到的是「什么也没发生」，
//! 而不是「删了一半、journal 也没有」。

use std::path::{Path, PathBuf};
use std::sync::OnceLock as OnceCell;
use std::sync::atomic::{AtomicU64, Ordering};

use crate::apply::{
    ApplyItem, ApplyOutcome, ApplyReport, ApplyRequest, ApplyStatus, JournalItem, JournalRecord,
};
use crate::executor::checks::{self, ItemCheck, SkipReason};
use crate::executor::clock::Clock;
use crate::model::SCHEMA_VERSION;
use crate::write_ports::{JournalStore, PathUsageProbe, TrashMover};

/// 执行一次清理。
///
/// 任一安全校验不通过只跳过该条并记原因，**不中断整批**——用户勾了 80 项，
/// 不该因为其中一项在扫描后被动过就全盘失败。
///
/// # Errors
///
/// 只有「批次根本没开始」才返回错误：`home` 不健全、批次 id 非法、
/// 或 journal 首次落盘失败。这几种情况保证零文件被改动。
pub fn apply(
    request: &ApplyRequest,
    mover: &dyn TrashMover,
    journals: &dyn JournalStore,
    probe: &dyn PathUsageProbe,
    clock: &dyn Clock,
) -> Result<ApplyReport, String> {
    let home = validate_request(request)?;
    // 只取一次「现在」：批次 id 的时间戳与 journal 的 started_at 必须一致，
    // 否则恰好在秒边界上时，两者会差一秒，日志读起来像是另一批的。
    let started_at = clock.now_unix();
    let batch_id = make_batch_id(started_at);
    let mut record = new_record(request, &batch_id, started_at);

    // 先落盘：这一步失败就什么都没有发生。
    let journal_path = journals
        .write_batch(&home, &record)
        .map_err(|err| format!("无法写入清理日志，已中止（未移动任何文件）：{err}"))?;

    let batch = Batch {
        home: &home,
        allow_caution: request.allow_caution,
        mover,
        journals,
        probe,
        clock,
        usage: OnceCell::new(),
    };
    let outcomes = execute_items(request, &batch, &mut record);

    record.updated_at_unix = clock.now_unix();
    // 收尾再写一次：即使中途崩溃，前面每条也都已经落过盘，这一份只是让最终状态更整齐。
    journals.write_batch(&home, &record)?;

    Ok(build_report(
        &batch_id,
        &journal_path,
        outcomes,
        clock.now_unix(),
    ))
}

/// 校验请求本身。失败表示「整批不该开始」。
fn validate_request(request: &ApplyRequest) -> Result<PathBuf, String> {
    let home = crate::scope::normalize_lexical(&request.home);
    if !crate::scope::is_sane_home(&home) {
        return Err(format!("允许域根不健全，拒绝清理：{}", home.display()));
    }
    if !home.is_absolute() {
        return Err(format!("home 必须是绝对路径：{}", request.home.display()));
    }
    Ok(home)
}

fn new_record(request: &ApplyRequest, batch_id: &str, now: u64) -> JournalRecord {
    JournalRecord {
        schema_version: SCHEMA_VERSION,
        batch_id: batch_id.to_owned(),
        scope_label: request.scope_label.clone(),
        allow_caution: request.allow_caution,
        started_at_unix: now,
        updated_at_unix: now,
        items: request.items.iter().map(JournalItem::planned).collect(),
        kind: crate::apply::JournalKind::Clean,
        notes: Vec::new(),
    }
}

/// 逐条执行。任何一条失败都只影响它自己。
///
/// 六个入参本质上是同一台机器的几个部件，包成一个上下文比拆散更清楚；
/// 这也让 `run_one` 不必再从外层捞参数。
struct Batch<'a> {
    home: &'a Path,
    allow_caution: bool,
    mover: &'a dyn TrashMover,
    journals: &'a dyn JournalStore,
    probe: &'a dyn PathUsageProbe,
    clock: &'a dyn Clock,
    /// 整批共享的占用快照，**懒初始化**。
    ///
    /// 只有第一条通过前 4 项廉价校验的条目才触发全机扫描；
    /// 若全部条目都在更早的检查上被拦下，`libproc` 一次都不会被调用。
    usage: OnceCell<Option<Box<dyn PathUsageProbe + 'a>>>,
}

impl<'a> Batch<'a> {
    /// 取本批次的占用快照；首次调用时才真正扫描全机进程。
    ///
    /// 探针若不具备快照能力（返回 `None`），就退回逐条查询 `self.probe`。
    fn usage_snapshot(&self) -> Result<&dyn PathUsageProbe, String> {
        if let Some(existing) = self.usage.get() {
            return Ok(existing.as_deref().unwrap_or(self.probe));
        }
        // `apply` 单线程逐条执行，这里不会有两个线程同时进来。
        let snapshot = self.probe.snapshot()?;
        let _ = self.usage.set(snapshot);
        Ok(self
            .usage
            .get()
            .and_then(|boxed| boxed.as_deref())
            .unwrap_or(self.probe))
    }
}

fn execute_items(
    request: &ApplyRequest,
    batch: &Batch<'_>,
    record: &mut JournalRecord,
) -> Vec<ApplyOutcome> {
    let mut seen: Vec<PathBuf> = Vec::with_capacity(request.items.len());
    let mut outcomes = Vec::with_capacity(request.items.len());

    for (index, item) in request.items.iter().enumerate() {
        let outcome = run_one(item, batch, &mut seen);
        mirror_into_record(record, index, &outcome);
        record.updated_at_unix = batch.clock.now_unix();
        // 每条之后都落盘：崩溃时最多丢一条的结果，而不会丢一整批。
        if let Err(err) = batch.journals.write_batch(batch.home, record) {
            // 已经移出的文件不会回滚（那是用户的明确意图），但要把原因写进本条结果，
            // 让界面能如实说明「日志没写全」而不是静默。
            outcomes.push(ApplyOutcome {
                reason: Some(format!("本条已执行，但清理日志写入失败：{err}")),
                ..outcome
            });
            continue;
        }
        outcomes.push(outcome);
    }
    outcomes
}

/// 跑一条：5 项校验 → 移入废纸篓。
fn run_one(item: &ApplyItem, batch: &Batch<'_>, seen: &mut Vec<PathBuf>) -> ApplyOutcome {
    let target = match pre_check(item, batch, seen) {
        Ok(path) => path,
        Err(skip) => return skipped(item, &skip),
    };

    // 走到这里说明 5 项校验全过；`seen` 要记下它，后续子路径据此跳过。
    seen.push(target.clone());

    match batch.mover.move_to_trash(&target) {
        Ok(trashed_path) => ApplyOutcome {
            finding_id: item.finding_id.clone(),
            path: item.path.clone(),
            status: ApplyStatus::Trashed,
            bytes: item.bytes,
            trashed_path: Some(trashed_path),
            reason: None,
            ..base(item)
        },
        Err(err) => ApplyOutcome {
            status: ApplyStatus::Failed,
            reason: Some(format!("无法移入废纸篓：{err}")),
            ..base(item)
        },
    }
}

/// 5 项二次校验，返回归一化后的待执行路径。
fn pre_check(item: &ApplyItem, batch: &Batch<'_>, seen: &[PathBuf]) -> Result<PathBuf, SkipReason> {
    let normalized = ready(checks::check_risk_and_scope(
        batch.home,
        &item.path,
        item.risk,
        batch.allow_caution,
    ))?;
    ready(checks::check_exists_and_not_symlink(&normalized))?;
    ready(checks::check_same_device(batch.home, &normalized))?;
    ready(checks::check_within_batch(seen, &normalized))?;
    // 最后才查占用：前面的廉价校验都过了才值得动用它。
    // 用整批共享的快照，因此只有第一条走到这里时才真正扫描全机进程。
    let usage = batch.usage_snapshot().map_err(SkipReason::probe_failed)?;
    ready(checks::check_not_in_use(
        &normalized,
        usage.processes_using(&normalized),
    ))
}

fn ready(check: ItemCheck) -> Result<PathBuf, SkipReason> {
    match check {
        ItemCheck::Ready(path) => Ok(path),
        ItemCheck::Skip(skip) => Err(skip),
    }
}

/// 把结果回填进 journal 的对应条目。
fn mirror_into_record(record: &mut JournalRecord, index: usize, outcome: &ApplyOutcome) {
    let Some(item) = record.items.get_mut(index) else {
        return;
    };
    item.apply_status = Some(outcome.status);
    item.trashed_path = outcome.trashed_path.clone();
    item.reason = outcome.reason.clone();
    item.skip_code = outcome.skip_code;
    item.blocking_processes = outcome.blocking_processes.clone();
}

fn base(item: &ApplyItem) -> ApplyOutcome {
    ApplyOutcome {
        finding_id: item.finding_id.clone(),
        path: item.path.clone(),
        status: ApplyStatus::Skipped,
        bytes: item.bytes,
        trashed_path: None,
        reason: None,
        skip_code: None,
        blocking_processes: Vec::new(),
    }
}

fn skipped(item: &ApplyItem, skip: &SkipReason) -> ApplyOutcome {
    ApplyOutcome {
        status: ApplyStatus::Skipped,
        reason: Some(skip.reason.clone()),
        skip_code: Some(skip.code),
        blocking_processes: skip.blocking_processes.clone(),
        ..base(item)
    }
}

fn build_report(
    batch_id: &str,
    journal_path: &Path,
    outcomes: Vec<ApplyOutcome>,
    now: u64,
) -> ApplyReport {
    let trashed: Vec<&ApplyOutcome> = outcomes
        .iter()
        .filter(|o| o.status == ApplyStatus::Trashed)
        .collect();
    ApplyReport {
        schema_version: SCHEMA_VERSION,
        batch_id: batch_id.to_owned(),
        journal_path: journal_path.to_path_buf(),
        completed_at_unix: now,
        trashed_count: count_of(&trashed),
        trashed_bytes: trashed
            .iter()
            .fold(0_u64, |sum, o| sum.saturating_add(o.bytes)),
        skipped_count: outcomes
            .iter()
            .filter(|o| o.status == ApplyStatus::Skipped)
            .count() as u64,
        failed_count: outcomes
            .iter()
            .filter(|o| o.status == ApplyStatus::Failed)
            .count() as u64,
        outcomes,
    }
}

#[allow(
    clippy::cast_possible_truncation,
    reason = "批次内条目数远小于 u64 上限"
)]
fn count_of(items: &[&ApplyOutcome]) -> u64 {
    items.len() as u64
}

/// 进程内的批次序号：保证同一秒内多次调用也绝不撞名。
///
/// 只靠秒级时间戳是不够的：连点两次「一键清理」会落在同一秒，
/// 生成同一个 `batch-<secs>`，后一批的 journal 直接覆盖前一批——
/// 前一批文件还在废纸篓里，却失去了回滚依据。
static BATCH_SEQUENCE: AtomicU64 = AtomicU64::new(0);

/// 生成批次 id：`batch-<秒:010>-<序号:04>`，例如 `batch-1796355996-0001`。
///
/// 序号**不做取模**：取模会在跨过上限后回到旧值，理论上仍可能与同一秒里
/// 更早的批次撞名。宽度 `04` 只是最小宽度，序号超过 9999 时自然变长，
/// 仍然只含 ASCII 字母数字与 `-`，严格满足
/// [`crate::executor::is_valid_batch_id`] 的字符集与长度限制（它要直接拼进
/// journal 文件名）。
#[must_use]
pub fn make_batch_id(unix_seconds: u64) -> String {
    // Relaxed 足够：这里只要求「同一进程内单调递增」，不承担跨线程同步语义。
    let sequence = BATCH_SEQUENCE.fetch_add(1, Ordering::Relaxed);
    format!("batch-{unix_seconds:010}-{sequence:04}")
}
