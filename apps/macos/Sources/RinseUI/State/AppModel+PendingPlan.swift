import Foundation
import Observation
import RinseContract

/// 待处理摘要与调度状态的可观察容器。
@MainActor
@Observable
package final class PendingPlanState {
    /// 最近一次后台扫描摘要。
    package var snapshot: PendingPlanSnapshot?
    /// 当前定时代理状态。
    package var agentState: ScheduleAgentState = .disabled

    package init() {}
}

extension AppModel {
    /// 最近一次后台扫描摘要。
    package var pendingPlan: PendingPlanSnapshot? {
        get { pendingPlanState.snapshot }
        set { pendingPlanState.snapshot = newValue }
    }

    /// 当前定时扫描代理状态。
    package var scheduleAgentState: ScheduleAgentState {
        get { pendingPlanState.agentState }
        set { pendingPlanState.agentState = newValue }
    }

    /// 仅返回未忽略、未过期、无错误且确有回收项的摘要。
    package var actionablePendingPlan: PendingPlanSnapshot? {
        guard let plan = pendingPlan else { return nil }
        let now = UInt64(Date().timeIntervalSince1970)
        return plan.isActionable(now: now, intervalHours: config.schedule.intervalHours)
            ? plan : nil
    }

    /// 读取磁盘上的待处理摘要。
    package func refreshPendingPlan() async {
        guard let home = status?.home else { return }
        do {
            pendingPlan = try await engine.loadPendingPlan(home: home)
        } catch {
            configError = error.localizedDescription
        }
    }

    /// 读取代理当前状态，不修改 LaunchAgent。
    package func refreshScheduleAgentState() async {
        scheduleAgentState = await scheduleAgent.currentState()
    }

    /// 启动加载配置后的路径漂移自愈与摘要加载。
    package func reconcilePendingPlanAfterConfig() async {
        if config.schedule.enabled {
            scheduleAgentState = await scheduleAgent.sync(schedule: config.schedule)
        } else {
            scheduleAgentState = await scheduleAgent.currentState()
        }
    }

    /// 忽略待处理摘要；不存在时清空本地展示。
    package func dismissPendingPlan() async {
        guard let home = status?.home else { return }
        do {
            pendingPlan = try await engine.dismissPendingPlan(home: home)
        } catch {
            configError = error.localizedDescription
        }
    }

    /// 收起提醒并按摘要档位发起一次实时扫描；绝不执行后台清理。
    package func reviewPendingPlan() async {
        guard let plan = pendingPlan else { return }
        await dismissPendingPlan()
        panel = panelChoice(plan.panel)
        openScanResults()
        await scan()
    }

    private func panelChoice(_ preference: DefaultPanelPreference) -> PanelChoice {
        switch preference {
        case .auto, .unknown: .auto
        case .quick: .quick
        case .standard: .standard
        case .heavy: .heavy
        case .delicate: .delicate
        }
    }
}
