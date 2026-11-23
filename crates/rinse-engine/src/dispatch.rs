//! 选档与留痕：把「谁选的、为什么、用什么阈值」固化成 [`DispatchTrace`]。

use rinse_ai::{DispatchPolicy, HeuristicPolicy};
use rinse_core::{ChosenBy, DispatchTrace, Panel, PlanConfig, StatusReport};
use rinse_macos::PlatformError;

use crate::scan::PanelChoice;

/// 定下这次扫描用哪个档位，并留下决策痕迹。
///
/// `read_status` 只在自动选档时才会被调用：显式指定档位不需要读系统状态。
pub(crate) fn resolve_dispatch(
    choice: PanelChoice,
    read_status: impl FnOnce() -> Result<StatusReport, PlatformError>,
) -> (Panel, DispatchTrace) {
    if let Some(panel) = choice.explicit() {
        let reasons = vec!["用户指定档位".to_owned()];
        return (panel, dispatch_trace(ChosenBy::User, panel, reasons));
    }
    match read_status() {
        Ok(status) => {
            let decision = HeuristicPolicy.decide(&status.disk, &status.memory);
            (
                decision.panel,
                dispatch_trace(ChosenBy::Auto, decision.panel, decision.reasons),
            )
        }
        // 选档只是建议：读不到系统状态不该让整次扫描失败。退回最常用的标准洗，
        // 并把原因写进理由，让用户在结果里看得到。
        Err(err) => {
            let reasons = vec![format!("无法读取系统状态（{err}），退回标准洗")];
            (
                Panel::Standard,
                dispatch_trace(ChosenBy::Auto, Panel::Standard, reasons),
            )
        }
    }
}

/// 留痕里的阈值取自规划器对该档位实际使用的配置，保证「说的」和「做的」是同一份。
fn dispatch_trace(chosen_by: ChosenBy, panel: Panel, reasons: Vec<String>) -> DispatchTrace {
    let applied = PlanConfig::for_panel(panel);
    DispatchTrace {
        chosen_by,
        panel,
        min_bytes: applied.min_bytes,
        min_age_days: applied.min_age_days,
        reasons,
    }
}

#[cfg(test)]
mod tests {
    use std::path::PathBuf;

    use rinse_core::{DiskStat, FdaState, MemoryStat};

    use super::*;

    /// 一份磁盘可用率为 `available_percent`% 的系统状态。
    fn status_with_disk_available(available_percent: u64) -> StatusReport {
        let disk = DiskStat {
            total_bytes: 100,
            available_bytes: available_percent,
            important_available_bytes: available_percent,
            volume: "/".to_owned(),
        };
        StatusReport::new(
            PathBuf::from("/Users/alice"),
            None,
            disk,
            MemoryStat::default(),
            FdaState::Unknown,
        )
    }

    fn unreadable_status() -> Result<StatusReport, PlatformError> {
        Err(PlatformError::SysctlSize {
            name: "hw.memsize",
            actual: 4,
        })
    }

    #[test]
    fn explicit_choice_is_attributed_to_the_user_without_reading_status() {
        let (panel, trace) = resolve_dispatch(PanelChoice::Heavy, || {
            panic!("显式指定档位时不应读取系统状态")
        });

        assert_eq!(panel, Panel::Heavy);
        assert_eq!(trace.chosen_by, ChosenBy::User);
        assert_eq!(trace.panel, Panel::Heavy);
        assert_eq!(trace.reasons, ["用户指定档位"]);
    }

    #[test]
    fn auto_choice_follows_the_policy_and_is_attributed_to_it() {
        let (panel, trace) =
            resolve_dispatch(PanelChoice::Auto, || Ok(status_with_disk_available(70)));

        assert_eq!(panel, Panel::Quick, "可用率 70% 应选快洗");
        assert_eq!(trace.chosen_by, ChosenBy::Auto);
        assert_eq!(trace.panel, Panel::Quick);
        assert!(trace.reasons[0].contains("70.0%"), "{:?}", trace.reasons);
    }

    #[test]
    fn auto_choice_falls_back_to_standard_when_status_is_unreadable() {
        let (panel, trace) = resolve_dispatch(PanelChoice::Auto, unreadable_status);

        assert_eq!(panel, Panel::Standard);
        assert_eq!(trace.chosen_by, ChosenBy::Auto);
        assert!(
            trace.reasons[0].contains("退回标准洗") && trace.reasons[0].contains("hw.memsize"),
            "理由要说明退回了哪一档、以及为什么：{:?}",
            trace.reasons
        );
    }

    #[test]
    fn trace_thresholds_are_the_ones_the_planner_applies() {
        for choice in [
            PanelChoice::Quick,
            PanelChoice::Standard,
            PanelChoice::Heavy,
            PanelChoice::Delicate,
        ] {
            let (panel, trace) = resolve_dispatch(choice, unreadable_status);
            let applied = PlanConfig::for_panel(panel);
            assert_eq!(trace.min_bytes, applied.min_bytes, "{choice:?}");
            assert_eq!(trace.min_age_days, applied.min_age_days, "{choice:?}");
        }
    }
}
