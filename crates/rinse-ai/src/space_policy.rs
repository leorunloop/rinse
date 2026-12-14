//! 空间诊断的 AI 策略抽象。
//!
//! 输入只含脱敏后的目录名、体积与计数；不包含文件内容、用户名或完整路径。
//! 一期只提供确定性离线规则，未来可以在同一 trait 后面替换为模型实现。

use rinse_core::text::format_bytes;

/// 一个顶层目录的脱敏诊断信息。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SpaceDiagnosisDirectory {
    /// 目录展示名。
    pub name: String,
    /// 物理占用字节数。
    pub alloc_bytes: u64,
}

/// 一类切片的统计。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct SpaceCategoryStats {
    /// 文件数。
    pub count: u32,
    /// 物理字节数。
    pub alloc_bytes: u64,
}

/// 脱敏后的空间诊断摘要。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SpaceDiagnosisSummary {
    /// 扫描范围展示名（例如 `主目录`）。
    pub scope_label: String,
    /// 扫描计入的物理字节数。
    pub scanned_bytes: u64,
    /// 卷总容量。
    pub total_bytes: u64,
    /// 受限目录数。
    pub inaccessible_dir_count: u64,
    /// 顶层目录，按体积降序。
    pub top_directories: Vec<SpaceDiagnosisDirectory>,
    /// 大文件统计。
    pub large_files: SpaceCategoryStats,
    /// 久未变动文件统计。
    pub stale_files: SpaceCategoryStats,
    /// 安装包与归档统计。
    pub installers_archives: SpaceCategoryStats,
}

/// 规则层输出。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SpaceInsightAdvice {
    /// 策略名。
    pub policy: String,
    /// 一句话摘要。
    pub headline: String,
    /// 诚实边界说明。
    pub notes: Vec<String>,
}

/// 空间诊断策略。
pub trait SpaceInsightPolicy {
    /// 根据脱敏摘要给出一句可展示的归因。
    fn explain(&self, summary: &SpaceDiagnosisSummary) -> SpaceInsightAdvice;
}

/// 确定性离线策略。
#[derive(Debug, Default, Clone, Copy)]
pub struct HeuristicSpacePolicy;

impl SpaceInsightPolicy for HeuristicSpacePolicy {
    fn explain(&self, summary: &SpaceDiagnosisSummary) -> SpaceInsightAdvice {
        let headline = if summary.scanned_bytes == 0 {
            "还没有可分析的空间数据。".to_owned()
        } else {
            let top = summary
                .top_directories
                .first()
                .map(|directory| {
                    let share = percentage(directory.alloc_bytes, summary.scanned_bytes);
                    format!("{} 占 {share:.0}%", directory.name)
                })
                .unwrap_or_else(|| "目录分布尚未形成".to_owned());
            let stale = summary.stale_files;
            format!(
                "{top}；久未变动的大文件 {} 个，共 {}。",
                stale.count,
                format_bytes(stale.alloc_bytes)
            )
        };
        let mut notes = vec![
            "只根据目录名、扩展名与体积做确定性归因，不读取文件内容。".to_owned(),
            "APFS Clone 共享块无法在用户态低开销反查，局部求和可能略高于卷已用空间。".to_owned(),
        ];
        if summary.inaccessible_dir_count > 0 {
            notes.push(format!(
                "另有 {} 个受限目录未计入，授予完全磁盘访问权限后可看到更完整的分布。",
                summary.inaccessible_dir_count
            ));
        }
        SpaceInsightAdvice {
            policy: "heuristic".to_owned(),
            headline,
            notes,
        }
    }
}

fn percentage(part: u64, total: u64) -> f64 {
    if total == 0 {
        return 0.0;
    }
    part as f64 * 100.0 / total as f64
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn heuristic_names_the_largest_directory() {
        let summary = SpaceDiagnosisSummary {
            scope_label: "主目录".to_owned(),
            scanned_bytes: 1_000,
            total_bytes: 10_000,
            inaccessible_dir_count: 0,
            top_directories: vec![SpaceDiagnosisDirectory {
                name: "Downloads".to_owned(),
                alloc_bytes: 600,
            }],
            large_files: SpaceCategoryStats::default(),
            stale_files: SpaceCategoryStats {
                count: 2,
                alloc_bytes: 300,
            },
            installers_archives: SpaceCategoryStats::default(),
        };
        let advice = HeuristicSpacePolicy.explain(&summary);
        assert!(advice.headline.contains("Downloads"));
        assert!(advice.headline.contains("60%"));
        assert_eq!(advice.policy, "heuristic");
    }
}
