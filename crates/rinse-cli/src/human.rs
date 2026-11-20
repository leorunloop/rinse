//! 中文人类输出的小工具：单位、标签、口径提示。
//!
//! 只做展示，不参与任何判断；JSON 输出完全不走这里。

use rinse_core::{EntryKind, FdaState, Plan, PressureLevel, Risk, WalkerKind};

/// 自适应单位（B / KB / MB / GB），一位小数，**十进制**（1 GB = 10^9 B）。
///
/// 用十进制而不是 GiB，是因为用户核对的对象全是十进制：Finder 的「可用」、
/// 活动监视器的内存分页、系统设置的「储存」都按 10^9 显示。实测同一块盘：
/// `926.3 GiB` 与 Finder 的 `994.6 GB` 是同一个数，混着显示会被当成对不上
/// （见 docs/phase1-stats-verification.md §4）。JSON 里仍然是原始字节，不受此影响。
#[must_use]
pub fn bytes_human(bytes: u64) -> String {
    const GB: f64 = 1_000_000_000.0;
    const MB: f64 = 1_000_000.0;
    const KB: f64 = 1_000.0;
    let value = bytes as f64;
    if value >= GB {
        format!("{:.1} GB", value / GB)
    } else if value >= MB {
        format!("{:.1} MB", value / MB)
    } else if value >= KB {
        format!("{:.1} KB", value / KB)
    } else {
        format!("{bytes} B")
    }
}

/// 固定 MB（表格里的单项大小，十进制），一位小数。
#[must_use]
pub fn megabytes(bytes: u64) -> String {
    format!("{:.1} MB", bytes as f64 / 1_000_000.0)
}

/// 百分比，一位小数。
#[must_use]
pub fn percent(value: f64) -> String {
    format!("{value:.1}%")
}

/// 风险等级的中文标签。
#[must_use]
pub const fn risk_zh(risk: Risk) -> &'static str {
    match risk {
        Risk::Safe => "安全",
        Risk::Caution => "谨慎",
        Risk::High => "高风险",
    }
}

/// 垃圾类型的中文标签。
#[must_use]
pub const fn kind_zh(kind: EntryKind) -> &'static str {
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

/// 完全磁盘访问状态的中文说法。
#[must_use]
pub const fn fda_zh(state: FdaState) -> &'static str {
    match state {
        FdaState::Granted => "已开启（granted）",
        FdaState::Denied => "未开启（denied）",
        FdaState::Unknown => "未知（unknown）",
    }
}

/// 内存压力等级的中文说法。
///
/// `critical` 用「危急」而不是「紧张」：后者听起来像「可用空间紧张」这类容量描述，
/// 会让人误以为压力是算出来的百分比；内核实际报的是等级（分析稿 §D2）。
#[must_use]
pub const fn pressure_zh(pressure: PressureLevel) -> &'static str {
    match pressure {
        PressureLevel::Normal => "正常",
        PressureLevel::Warning => "偏高",
        PressureLevel::Critical => "危急",
        PressureLevel::Unknown => "未知",
    }
}

/// 遍历实现的中文说法。
#[must_use]
pub const fn walker_zh(walker: WalkerKind) -> &'static str {
    match walker {
        WalkerKind::Fast => "fast（getattrlistbulk）",
        WalkerKind::Portable => "portable（walkdir）",
        WalkerKind::Fake => "fake（测试注入）",
    }
}

/// 距最后一次变动的天数（`age_days` 用的是 newest 时间）。
#[must_use]
pub fn age_zh(age_days: Option<u64>) -> String {
    match age_days {
        Some(0) => "今天".to_owned(),
        Some(1) => "1 天前".to_owned(),
        Some(days) => format!("{days} 天前"),
        None => "时间未知".to_owned(),
    }
}

/// 残留类别（`UninstallCandidate::category`）的中文标签；未知类别原样显示。
#[must_use]
pub fn category_zh(category: &str) -> &str {
    match category {
        "launch_agent" => "LaunchAgent",
        "launch_daemon" => "LaunchDaemon",
        "application_support" => "应用支持",
        "preferences" => "偏好设置",
        "caches" => "缓存",
        "containers" => "沙盒容器",
        "group_containers" => "共享容器",
        "saved_state" => "窗口恢复状态",
        "logs" => "日志",
        other => other,
    }
}

/// 选档方式的中文说法：`chosen_by` 只会是 `auto` 或 `user`。
#[must_use]
pub fn chosen_by_zh(chosen_by: &str) -> &str {
    match chosen_by {
        "auto" => "策略自动选档",
        "user" => "用户指定",
        other => other,
    }
}

/// 可回收空间的表述。
///
/// **展示规则**（`docs/safety-model.md` §2/§5）：只要扫描不完整——`partial = true`
/// **或**存在不可读目录（`unreadable_dirs > 0`）——就不得把数字说成精确值，
/// 必须标注为下界并说明原因。没有完全磁盘访问时这条最常触发。
#[must_use]
pub fn reclaimable(plan: &Plan) -> String {
    let unreadable = plan.scan.unreadable_dirs;
    if !plan.scan.partial && unreadable == 0 {
        return format!("约 {}", bytes_human(plan.reclaimable_bytes));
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
        bytes_human(plan.reclaimable_bytes),
        causes.join("；")
    )
}

#[cfg(test)]
mod tests {
    use super::*;
    use rinse_core::{DispatchTrace, MIB, Panel, Plan, ScanStats, WalkerKind};

    /// 构造一份只关心 scan 口径的 `Plan`；可回收量固定 36 GiB（= 38.7 GB）。
    fn plan_with(partial: bool, unreadable_dirs: u64) -> Plan {
        Plan {
            schema_version: 2,
            panel: Panel::Quick,
            generated_at_unix: 0,
            findings: Vec::new(),
            selected: Vec::new(),
            skipped: Vec::new(),
            reclaimable_bytes: 36 * 1024 * MIB,
            dispatch: DispatchTrace {
                chosen_by: "user".to_owned(),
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
    fn reclaimable_is_precise_only_when_scan_is_complete() {
        assert_eq!(reclaimable(&plan_with(false, 0)), "约 38.7 GB");
    }

    #[test]
    fn unreadable_dirs_force_a_lower_bound_without_partial() {
        // 本机实测：无 FDA 时 quick 有 11 个目录不可读，但 partial=false。
        let text = reclaimable(&plan_with(false, 11));
        assert!(text.starts_with("至少约 38.7 GB"), "{text}");
        assert!(text.contains("另有 11 个目录不可读"), "{text}");
        assert!(text.contains("实际可能更多"), "{text}");
    }

    #[test]
    fn time_budget_forces_a_lower_bound_without_unreadable_dirs() {
        let text = reclaimable(&plan_with(true, 0));
        assert!(text.starts_with("至少约 38.7 GB"), "{text}");
        assert!(text.contains("时间预算"), "{text}");
    }

    #[test]
    fn pressure_labels_follow_kernel_levels() {
        // 四档都来自内核等级；critical 用「危急」，不再用让人误解的「紧张」。
        assert_eq!(pressure_zh(PressureLevel::Normal), "正常");
        assert_eq!(pressure_zh(PressureLevel::Warning), "偏高");
        assert_eq!(pressure_zh(PressureLevel::Critical), "危急");
        assert_eq!(pressure_zh(PressureLevel::Unknown), "未知");
    }
}
