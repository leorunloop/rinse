//! 命令行输出用的中文标签与措辞。
//!
//! 只做展示，不参与任何判断；`--json` 输出完全不走这里。
//! 字节与百分比的写法、面板与内存压力的说法是全仓共用的，在 `rinse_core::text`。

use rinse_core::text::format_bytes;
use rinse_core::{ChosenBy, EntryKind, FdaState, Plan, ResidueCategory, Risk, WalkerKind};
use unicode_width::UnicodeWidthStr;

/// 风险等级。
pub const fn risk_label(risk: Risk) -> &'static str {
    match risk {
        Risk::Safe => "安全",
        Risk::Caution => "谨慎",
        Risk::High => "高风险",
    }
}

/// 垃圾类型。
pub const fn kind_label(kind: EntryKind) -> &'static str {
    match kind {
        EntryKind::Cache => "缓存",
        EntryKind::Log => "日志",
        EntryKind::SavedState => "窗口恢复状态",
        EntryKind::DerivedData => "Xcode 派生数据",
        EntryKind::Archive => "Xcode 归档",
        EntryKind::DeviceSupport => "真机符号缓存",
        EntryKind::Trash => "废纸篓",
        EntryKind::LargeFile => "大文件",
        EntryKind::UninstallResidue => "卸载残留",
        EntryKind::Other => "其他",
    }
}

/// 完全磁盘访问状态；括号里是 JSON 里的取值，方便对照。
pub const fn fda_label(state: FdaState) -> &'static str {
    match state {
        FdaState::Granted => "已开启（granted）",
        FdaState::Denied => "未开启（denied）",
        FdaState::Unknown => "未知（unknown）",
    }
}

/// 遍历实现；括号里是它背后的机制。
pub const fn walker_label(walker: WalkerKind) -> &'static str {
    match walker {
        WalkerKind::Fast => "fast（getattrlistbulk）",
        WalkerKind::Portable => "portable（walkdir）",
        WalkerKind::Fake => "fake（测试注入）",
    }
}

/// 距最后一次变动多久。
pub fn age_label(age_days: Option<u64>) -> String {
    match age_days {
        Some(0) => "今天".to_owned(),
        Some(days) => format!("{days} 天前"),
        None => "时间未知".to_owned(),
    }
}

/// 残留位置的类别。
pub const fn residue_category_label(category: ResidueCategory) -> &'static str {
    match category {
        ResidueCategory::LaunchAgent => "LaunchAgent",
        ResidueCategory::ApplicationSupport => "应用支持",
        ResidueCategory::Preferences => "偏好设置",
        ResidueCategory::Caches => "缓存",
        ResidueCategory::Containers => "沙盒容器",
        ResidueCategory::GroupContainers => "共享容器",
        ResidueCategory::SavedState => "窗口恢复状态",
        ResidueCategory::Logs => "日志",
    }
}

/// 档位是谁选的。
pub const fn chosen_by_label(chosen_by: ChosenBy) -> &'static str {
    match chosen_by {
        ChosenBy::Auto => "策略自动选档",
        ChosenBy::User => "用户指定",
    }
}

/// 可回收空间的表述。
///
/// 只要扫描不完整——时间预算用尽（`partial`）**或**有目录读不到（`unreadable_dirs > 0`）——
/// 这个数字就只是下界，必须写成「至少」并说明原因（规则见 `docs/架构设计/002-安全模型.md` §5）。
/// 没有完全磁盘访问时这条最常触发。
pub fn reclaimable_summary(plan: &Plan) -> String {
    let unreadable = plan.scan.unreadable_dirs;
    if !plan.scan.partial && unreadable == 0 {
        return format!("约 {}", format_bytes(plan.reclaimable_bytes));
    }

    let mut causes = Vec::new();
    if unreadable > 0 {
        causes.push(format!("另有 {unreadable} 个目录不可读"));
    }
    if plan.scan.partial {
        causes.push("扫描按时间预算提前收尾".to_owned());
    }
    format!(
        "至少约 {}（{}，实际可能更多）",
        format_bytes(plan.reclaimable_bytes),
        causes.join("；")
    )
}

/// 在右侧补空格到 `columns` 个**显示列**。
///
/// 不能用 `{:<N}`：它按字符数补齐，而一个汉字占两列，中英文混排的列会错位。
pub fn pad_to_columns(text: &str, columns: usize) -> String {
    let padding = columns.saturating_sub(text.width());
    format!("{text}{}", " ".repeat(padding))
}

#[cfg(test)]
mod tests {
    use rinse_core::{DispatchTrace, MIB, Panel, SCHEMA_VERSION, ScanStats};

    use super::*;

    /// 一份只关心完整性标记的 `Plan`；可回收量固定为 36 GiB（十进制写法 38.7 GB）。
    fn plan_with(partial: bool, unreadable_dirs: u64) -> Plan {
        Plan {
            schema_version: SCHEMA_VERSION,
            panel: Panel::Quick,
            generated_at_unix: 0,
            findings: Vec::new(),
            selected: Vec::new(),
            skipped: Vec::new(),
            reclaimable_bytes: 36 * 1024 * MIB,
            dispatch: DispatchTrace {
                chosen_by: ChosenBy::User,
                panel: Panel::Quick,
                min_bytes: MIB,
                min_age_days: 0,
                reasons: vec!["用户指定档位".to_owned()],
            },
            scan: ScanStats {
                targets_scanned: 0,
                files: 0,
                dirs: 0,
                bytes: 0,
                elapsed_ms: 0,
                walker: WalkerKind::Fake,
                partial,
                unreadable_dirs,
                warnings: Vec::new(),
            },
        }
    }

    #[test]
    fn reclaimable_is_stated_plainly_only_when_the_scan_is_complete() {
        assert_eq!(reclaimable_summary(&plan_with(false, 0)), "约 38.7 GB");
    }

    #[test]
    fn unreadable_dirs_make_it_a_lower_bound_even_without_partial() {
        let text = reclaimable_summary(&plan_with(false, 11));
        assert!(text.starts_with("至少约 38.7 GB"), "{text}");
        assert!(text.contains("另有 11 个目录不可读"), "{text}");
        assert!(text.contains("实际可能更多"), "{text}");
    }

    #[test]
    fn an_exhausted_time_budget_makes_it_a_lower_bound() {
        let text = reclaimable_summary(&plan_with(true, 0));
        assert!(text.starts_with("至少约 38.7 GB"), "{text}");
        assert!(text.contains("时间预算"), "{text}");
    }

    #[test]
    fn padding_counts_display_columns_not_characters() {
        // 「安全」两个字占 4 列，「高风险」三个字占 6 列：补到 8 列后末尾对齐。
        assert_eq!(pad_to_columns("安全", 8), "安全    ");
        assert_eq!(pad_to_columns("高风险", 8), "高风险  ");
        assert_eq!(pad_to_columns("abc", 8), "abc     ");
        // 已经超宽就原样返回，不截断。
        assert_eq!(pad_to_columns("窗口恢复状态", 4), "窗口恢复状态");
    }

    #[test]
    fn age_reads_naturally() {
        assert_eq!(age_label(Some(0)), "今天");
        assert_eq!(age_label(Some(1)), "1 天前");
        assert_eq!(age_label(Some(45)), "45 天前");
        assert_eq!(age_label(None), "时间未知");
    }
}
