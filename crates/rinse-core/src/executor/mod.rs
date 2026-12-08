//! 写路径执行层：`apply`（移入废纸篓）与 `rollback`（逆序放回）。
//!
//! 分工：
//! - [`mod@apply`]：[`executor::apply`](crate::executor::apply)，5 项二次校验 + 逐条执行；
//! - [`mod@rollback`]：[`executor::rollback`](crate::executor::rollback)，按 journal 逆序放回；
//! - [`checks`]：两个用例共用的路径与批次 id 校验；
//! - [`clock`]：可注入的时间源，让报告与 journal 在测试里可复现。
//!
//! 这一层只做决策与记账，不自己做 IO：废纸篓与 journal 由 [`TrashMover`] /
//! [`JournalStore`] 注入，因此整个状态机可以在没有磁盘的环境里被完整测试。
//!
//! 不变式（任何改动都不得破坏）：
//! 1. journal 落盘成功之前，一个文件都不动；
//! 2. 任何情况下都不执行 `High` 风险项；
//! 3. 单条失败不中断整批，结果逐条记账。

mod apply;
mod checks;
mod clock;
mod rollback;
mod uninstall;
mod uninstall_rollback;

use std::path::Path;

use crate::model::{Operation, Plan};

pub use apply::{apply, make_batch_id};
pub use checks::{is_valid_batch_id, sanitized_trash_dir};
pub use clock::{Clock, FixedClock, SystemClock};
pub use rollback::rollback;
pub use uninstall::{apply_uninstall, record_privileged};
pub use uninstall_rollback::{record_privileged_rollback, rollback_uninstall};

/// 把计划翻译成待执行的操作清单（纯映射，不产生 IO）。
#[must_use]
pub fn operations(plan: &Plan) -> Vec<Operation> {
    let mut ops = Vec::with_capacity(plan.selected.len());
    for item in &plan.selected {
        let Some(finding) = plan.findings.iter().find(|f| f.id == item.finding_id) else {
            continue;
        };
        ops.push(Operation {
            finding_id: finding.id.clone(),
            path: finding.path.clone(),
            action: item.action,
            bytes: finding.bytes,
            description: describe(item.action, &finding.path),
        });
    }
    ops
}

fn describe(action: crate::model::Action, path: &Path) -> String {
    match action {
        crate::model::Action::MoveToTrash => {
            format!("移入废纸篓（可恢复）：{}", path.display())
        }
        crate::model::Action::RemoveIfEmpty => format!("仅当为空时移除目录：{}", path.display()),
    }
}
