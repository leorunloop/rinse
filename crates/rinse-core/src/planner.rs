//! 规划：候选项 → 可预览、可解释的清理计划。
//!
//! 规划器只做判断，不碰磁盘。所有被排除的项都进 `skipped` 并带原因，
//! 保证 UI 能回答“为什么这块没被清理”。

use std::path::{Path, PathBuf};

use crate::model::{
    Action, DispatchTrace, EntryKind, Finding, Panel, Plan, Risk, SCHEMA_VERSION, ScanStats,
    SelectedItem, SkipNote, unix_now,
};
use crate::scope;

/// 1 MiB，所有阈值的基准单位。
pub const MIB: u64 = 1024 * 1024;

/// 档位对应的选择规则。
#[derive(Debug, Clone)]
pub struct PlanConfig {
    pub panel: Panel,
    /// 小于该字节数的候选直接忽略（噪音）。
    pub min_bytes: u64,
    /// 要求至少多少天未变动；0 表示不限制。
    ///
    /// 只作用于 `Caution` 及以上风险的项；`Safe` 项（缓存、日志、DerivedData）
    /// 不受年龄限制，否则「强力洗」会清得比「快洗」还少。
    pub min_age_days: u64,
    /// 是否允许 Caution/High 风险项入选。
    pub allow_high_risk: bool,
    /// 只允许这些类型；`None` 表示不限。
    pub kinds: Option<Vec<EntryKind>>,
}

impl PlanConfig {
    /// 四个面板的默认规则。
    ///
    /// 注：快洗与轻柔洗的选择集合相同（缓存 + 日志），差别在执行方式——
    /// 快洗是无人值守的一键档，轻柔洗要求逐项人工确认（M2/M3 的交互差异）。
    #[must_use]
    pub fn for_panel(panel: Panel) -> Self {
        let cache_and_log = Some(vec![EntryKind::Cache, EntryKind::Log]);
        match panel {
            Panel::Quick => Self {
                panel,
                min_bytes: MIB,
                min_age_days: 0,
                allow_high_risk: false,
                kinds: cache_and_log,
            },
            Panel::Standard => Self {
                panel,
                min_bytes: MIB,
                min_age_days: 0,
                allow_high_risk: false,
                kinds: None,
            },
            Panel::Heavy => Self {
                panel,
                min_bytes: MIB,
                min_age_days: 30,
                allow_high_risk: true,
                kinds: None,
            },
            Panel::Delicate => Self {
                panel,
                min_bytes: MIB,
                min_age_days: 0,
                allow_high_risk: false,
                kinds: cache_and_log,
            },
        }
    }

    /// 本档位允许的最高风险等级。
    #[must_use]
    pub fn max_risk(&self) -> Risk {
        if self.allow_high_risk {
            Risk::High
        } else {
            Risk::Safe
        }
    }
}

/// 把候选项按档位规则筛选成计划。
pub fn build(
    home: &Path,
    findings: Vec<Finding>,
    cfg: &PlanConfig,
    dispatch: DispatchTrace,
    scan: ScanStats,
) -> Plan {
    let max_risk = cfg.max_risk();
    let mut skipped: Vec<SkipNote> = Vec::new();
    let mut candidates: Vec<&Finding> = Vec::new();

    for finding in &findings {
        // 防御纵深：即使平台层出错，也不允许计划里出现 home 之外的路径。
        if let Err(err) = scope::ensure_under_home(home, &finding.path) {
            skipped.push(SkipNote {
                path: finding.path.clone(),
                reason: format!("越界，拒绝处理：{err}"),
            });
            continue;
        }
        if finding.bytes < cfg.min_bytes {
            skipped.push(SkipNote {
                path: finding.path.clone(),
                reason: format!("小于阈值 {} MiB", cfg.min_bytes / MIB),
            });
            continue;
        }
        if finding.risk > max_risk {
            skipped.push(SkipNote {
                path: finding.path.clone(),
                reason: format!("风险 {} 超出本档位上限 {}", finding.risk, max_risk),
            });
            continue;
        }
        if let Some(kinds) = &cfg.kinds
            && !kinds.contains(&finding.kind)
        {
            skipped.push(SkipNote {
                path: finding.path.clone(),
                reason: format!("类型 {} 不在本档位范围", finding.kind.id()),
            });
            continue;
        }
        // 年龄闸门只针对 Caution/High：缓存这类 Safe 项本来就是随时可清的，
        // 用 30 天门槛去卡它们会让「强力洗」清得比「快洗」还少（实测过的反面案例）。
        if cfg.min_age_days > 0 && finding.risk >= Risk::Caution {
            match finding.age_days {
                Some(days) if days >= cfg.min_age_days => {}
                Some(days) => {
                    skipped.push(SkipNote {
                        path: finding.path.clone(),
                        reason: format!("仅 {days} 天未变动，未达 {} 天", cfg.min_age_days),
                    });
                    continue;
                }
                None => {
                    skipped.push(SkipNote {
                        path: finding.path.clone(),
                        reason: "无法确定变动时间，保守跳过".to_owned(),
                    });
                    continue;
                }
            }
        }
        candidates.push(finding);
    }

    // 嵌套去重：父项已经包含子项时，子项不再单独入选，避免重复计数。
    candidates.sort_by(|a, b| {
        a.path
            .as_os_str()
            .len()
            .cmp(&b.path.as_os_str().len())
            .then_with(|| a.path.cmp(&b.path))
    });

    let mut selected_paths: Vec<PathBuf> = Vec::new();
    let mut selected: Vec<SelectedItem> = Vec::new();
    let mut reclaimable_bytes = 0_u64;

    for finding in candidates {
        if let Some(parent) = selected_paths
            .iter()
            .find(|parent| finding.path.starts_with(parent.as_path()))
        {
            skipped.push(SkipNote {
                path: finding.path.clone(),
                reason: format!("已包含在 {} 中", parent.display()),
            });
            continue;
        }
        selected_paths.push(finding.path.clone());
        selected.push(SelectedItem {
            finding_id: finding.id.clone(),
            action: Action::MoveToTrash,
            risk: finding.risk,
        });
        reclaimable_bytes = reclaimable_bytes.saturating_add(finding.bytes);
    }

    Plan {
        schema_version: SCHEMA_VERSION,
        panel: cfg.panel,
        generated_at_unix: unix_now(),
        findings,
        selected,
        skipped,
        reclaimable_bytes,
        dispatch,
        scan,
    }
}
