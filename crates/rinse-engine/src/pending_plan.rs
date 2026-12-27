//! 定时只读扫描用例与待处理摘要编排。

use std::path::Path;

use rinse_core::{
    DefaultPanelPreference, PendingPlanSnapshot, PendingPlanStore, Plan, Risk, unix_now,
};
use rinse_macos::{FilePendingPlanStore, RinsedRunLock};

use crate::EngineError;
use crate::scan::{PanelChoice, ScanRequest, WalkerChoice, plan_scan};

/// 一次定时扫描调用的结果。
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ScheduledScanOutcome {
    /// 配置未启用且未强制运行。
    Disabled,
    /// 已有另一个守护进程实例持有运行锁。
    AlreadyRunning,
    /// 已完成一次扫描（成功或失败摘要均已落盘）。
    Completed(PendingPlanSnapshot),
}

/// 执行一次定时只读扫描并原子保存轻量摘要。
///
/// # Errors
///
/// 读取配置、获取锁或保存摘要失败时返回错误；扫描失败会写进摘要并返回 `Completed`。
pub fn run_scheduled_scan(home: &Path, force: bool) -> Result<ScheduledScanOutcome, EngineError> {
    let Some(_lock) = RinsedRunLock::try_acquire(home)? else {
        return Ok(ScheduledScanOutcome::AlreadyRunning);
    };
    let config = crate::config::load_config(home)?;
    run_scheduled_scan_resolved(&FilePendingPlanStore, home, force, config)
}

#[cfg(test)]
fn run_scheduled_scan_with(
    configs: &dyn rinse_core::ConfigStore,
    plans: &dyn PendingPlanStore,
    home: &Path,
    force: bool,
) -> Result<ScheduledScanOutcome, EngineError> {
    let config = configs.load(home)?.unwrap_or_default();
    run_scheduled_scan_resolved(plans, home, force, config)
}

fn run_scheduled_scan_resolved(
    plans: &dyn PendingPlanStore,
    home: &Path,
    force: bool,
    config: rinse_core::RinseConfig,
) -> Result<ScheduledScanOutcome, EngineError> {
    if !force && !config.schedule.enabled {
        return Ok(ScheduledScanOutcome::Disabled);
    }
    let panel = panel_choice(config.schedule.panel);
    let request = ScanRequest {
        home: home.to_path_buf(),
        panel,
        walker: WalkerChoice::Fast,
        max_seconds: None,
        progress: false,
        target_ids: Vec::new(),
    };
    let snapshot = match plan_scan(&request) {
        Ok(plan) => snapshot_from_plan(&plan, config.schedule.panel),
        Err(error) => PendingPlanSnapshot {
            run_at_unix: unix_now(),
            panel: config.schedule.panel,
            resolved_panel: resolved_panel(panel).to_owned(),
            last_error: Some(error.to_string()),
            ..PendingPlanSnapshot::default()
        },
    };
    plans.save(home, &snapshot)?;
    Ok(ScheduledScanOutcome::Completed(snapshot))
}

fn panel_choice(panel: DefaultPanelPreference) -> PanelChoice {
    match panel {
        DefaultPanelPreference::Auto => PanelChoice::Auto,
        DefaultPanelPreference::Quick => PanelChoice::Quick,
        DefaultPanelPreference::Standard => PanelChoice::Standard,
        DefaultPanelPreference::Heavy => PanelChoice::Heavy,
        DefaultPanelPreference::Delicate => PanelChoice::Delicate,
    }
}

fn resolved_panel(panel: PanelChoice) -> &'static str {
    panel.explicit().map_or("auto", |value| value.id())
}

fn snapshot_from_plan(plan: &Plan, preference: DefaultPanelPreference) -> PendingPlanSnapshot {
    let mut safe_bytes = 0_u64;
    let mut caution_bytes = 0_u64;
    for selected in &plan.selected {
        let Some(finding) = plan
            .findings
            .iter()
            .find(|item| item.id == selected.finding_id)
        else {
            continue;
        };
        match selected.risk {
            Risk::Safe => safe_bytes = safe_bytes.saturating_add(finding.bytes),
            Risk::Caution => caution_bytes = caution_bytes.saturating_add(finding.bytes),
            Risk::High => {}
        }
    }
    PendingPlanSnapshot {
        run_at_unix: unix_now(),
        panel: preference,
        resolved_panel: plan.panel.id().to_owned(),
        reclaimable_bytes: plan.reclaimable_bytes,
        item_count: plan.selected.len(),
        safe_bytes,
        caution_bytes,
        warnings: plan.scan.warnings.clone(),
        ..PendingPlanSnapshot::default()
    }
}

/// 读取待处理摘要；文件不存在或损坏时返回错误或 `None`。
///
/// # Errors
///
/// 存储不可读或 JSON 损坏时返回错误。
pub fn load_pending_plan(home: &Path) -> Result<Option<PendingPlanSnapshot>, EngineError> {
    Ok(FilePendingPlanStore.load(home)?)
}

/// 将现有摘要标记为已忽略并原子覆写；文件不存在返回 `Ok(None)`。
///
/// # Errors
///
/// 读取或写入失败时返回错误。
pub fn dismiss_pending_plan(home: &Path) -> Result<Option<PendingPlanSnapshot>, EngineError> {
    let Some(mut snapshot) = FilePendingPlanStore.load(home)? else {
        return Ok(None);
    };
    snapshot.dismissed = true;
    FilePendingPlanStore.save(home, &snapshot)?;
    Ok(Some(snapshot))
}

#[cfg(test)]
mod tests {
    use std::path::Path;
    use std::sync::Mutex;

    use rinse_core::{
        ConfigStore, DefaultPanelPreference, PendingPlanSnapshot, PendingPlanStore, RinseConfig,
    };
    use rinse_macos::FileConfigStore;
    use rinse_testkit::FixtureHome;

    use super::{ScheduledScanOutcome, dismiss_pending_plan, run_scheduled_scan_with};

    #[derive(Default)]
    struct MemoryPlans(Mutex<Option<PendingPlanSnapshot>>);

    impl PendingPlanStore for MemoryPlans {
        fn load(
            &self,
            _home: &Path,
        ) -> Result<Option<PendingPlanSnapshot>, rinse_core::PendingPlanError> {
            Ok(self.0.lock().expect("lock").clone())
        }

        fn save(
            &self,
            _home: &Path,
            snapshot: &PendingPlanSnapshot,
        ) -> Result<(), rinse_core::PendingPlanError> {
            *self.0.lock().expect("lock") = Some(snapshot.clone());
            Ok(())
        }
    }

    fn config(home: &FixtureHome, enabled: bool, excluded: Vec<std::path::PathBuf>) -> RinseConfig {
        let mut value = RinseConfig {
            excluded_paths: excluded,
            ..RinseConfig::default()
        };
        value.schedule.enabled = enabled;
        value.schedule.panel = DefaultPanelPreference::Quick;
        FileConfigStore
            .save(home.path(), &value)
            .expect("save config");
        value
    }

    #[test]
    fn disabled_short_circuits_without_write() {
        let home = FixtureHome::empty();
        let _ = config(&home, false, Vec::new());
        let plans = MemoryPlans::default();
        let outcome =
            run_scheduled_scan_with(&FileConfigStore, &plans, home.path(), false).expect("run");
        assert_eq!(outcome, ScheduledScanOutcome::Disabled);
        assert!(plans.0.lock().expect("lock").is_none());
    }

    #[test]
    fn force_scans_when_disabled() {
        let home = FixtureHome::empty();
        let _ = config(&home, false, Vec::new());
        let plans = MemoryPlans::default();
        let outcome =
            run_scheduled_scan_with(&FileConfigStore, &plans, home.path(), true).expect("run");
        assert!(matches!(outcome, ScheduledScanOutcome::Completed(_)));
        assert!(plans.0.lock().expect("lock").is_some());
    }

    #[test]
    fn excluded_path_is_not_in_snapshot() {
        let home = FixtureHome::empty();
        home.write_file("Library/Caches/rinse-fixture/blob.bin", 4096);
        let excluded = home.path().join("Library/Caches");
        let _ = config(&home, true, vec![excluded]);
        let plans = MemoryPlans::default();
        let outcome =
            run_scheduled_scan_with(&FileConfigStore, &plans, home.path(), false).expect("run");
        let ScheduledScanOutcome::Completed(snapshot) = outcome else {
            panic!("completed");
        };
        assert_eq!(snapshot.reclaimable_bytes, 0);
        assert_eq!(snapshot.item_count, 0);
    }

    #[test]
    fn dismiss_preserves_run_time() {
        let home = FixtureHome::empty();
        let saved = PendingPlanSnapshot {
            run_at_unix: 123,
            dismissed: false,
            ..PendingPlanSnapshot::default()
        };
        rinse_macos::FilePendingPlanStore
            .save(home.path(), &saved)
            .expect("save");
        let dismissed = dismiss_pending_plan(home.path())
            .expect("dismiss")
            .expect("some");
        assert!(dismissed.dismissed);
        assert_eq!(dismissed.run_at_unix, 123);
    }
}
