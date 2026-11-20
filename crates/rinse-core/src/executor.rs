//! 执行层（M1 只有渲染，没有任何写操作）。
//!
//! 真正的 `MoveToTrash` 由 M2 实现：届时这里会多一个 `FileOps` trait 的真实实现，
//! 以及可回滚的 journal。现在只把计划翻译成人能读的操作清单。

use std::path::Path;

use crate::model::{Action, Operation, Plan};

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

fn describe(action: Action, path: &Path) -> String {
    match action {
        Action::MoveToTrash => format!("移入废纸篓（可恢复）：{}", path.display()),
        Action::RemoveIfEmpty => format!("仅当为空时移除目录：{}", path.display()),
    }
}
