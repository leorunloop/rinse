import Foundation
import Testing

@testable import RinseContract
@testable import RinseUI

private actor FakeScheduleAgent: ScheduleAgentManaging {
    private var state: ScheduleAgentState = .disabled
    private var nextSyncState: ScheduleAgentState = .active
    private(set) var syncCalls: [ScheduleConfig] = []
    private(set) var runCount = 0

    func setNextSyncState(_ next: ScheduleAgentState) { nextSyncState = next }
    func setCurrentState(_ next: ScheduleAgentState) { state = next }

    func sync(schedule: ScheduleConfig) async -> ScheduleAgentState {
        syncCalls.append(schedule)
        state = nextSyncState
        return state
    }

    func currentState() async -> ScheduleAgentState { state }

    func runOnceNow() async throws { runCount += 1 }
}

@MainActor
@Suite struct AppModelPendingPlanTests {
    private func freshPlan(panel: DefaultPanelPreference = .standard) -> PendingPlanSnapshot {
        PendingPlanSnapshot(
            runAtUnix: UInt64(Date().timeIntervalSince1970),
            panel: panel,
            resolvedPanel: "standard",
            reclaimableBytes: 2_048,
            itemCount: 3
        )
    }

    @Test func startupSyncsEnabledScheduleAndLoadsPendingPlan() async {
        let engine = FakeEngine()
        var config = RinseConfig.default
        config.schedule.enabled = true
        config.schedule.intervalHours = 48
        engine.setConfig(config)
        let plan = freshPlan()
        engine.setPendingPlan(plan)
        let agent = FakeScheduleAgent()
        let model = AppModel(engine: engine, scheduleAgent: agent)

        await model.loadConfig()

        #expect(model.pendingPlan == plan)
        #expect(model.scheduleAgentState == .active)
        #expect(await agent.syncCalls == [config.schedule])
        #expect(engine.pendingPlanHomeCalls == ["/Users/alice"])
    }

    @Test func reviewDismissesSwitchesPanelAndScansImmediately() async {
        let engine = FakeEngine()
        let plan = freshPlan(panel: .quick)
        engine.setPendingPlan(plan)
        var dismissed = plan
        dismissed.dismissed = true
        engine.setDismissPendingPlanResult(dismissed)
        let model = AppModel(engine: engine)
        await model.refreshStatus()
        model.pendingPlan = plan

        await model.reviewPendingPlan()

        #expect(model.panel == .quick)
        #expect(model.route == .scan)
        #expect(engine.dismissPendingPlanCalls == ["/Users/alice"])
        #expect(engine.scanRequests.count == 1)
        #expect(engine.scanRequests.first?.panel == .quick)
        #expect(model.actionablePendingPlan == nil)
    }

    @Test func dismissHidesTheOverviewBanner() async {
        let engine = FakeEngine()
        let plan = freshPlan()
        var dismissed = plan
        dismissed.dismissed = true
        engine.setDismissPendingPlanResult(dismissed)
        let model = AppModel(engine: engine)
        await model.refreshStatus()
        model.pendingPlan = plan
        #expect(model.actionablePendingPlan == plan)

        await model.dismissPendingPlan()

        #expect(model.pendingPlan?.dismissed == true)
        #expect(model.actionablePendingPlan == nil)
    }

    @Test func settingsSaveDrivesAgentSync() async {
        let engine = FakeEngine()
        let agent = FakeScheduleAgent()
        let settings = SettingsModel(engine: engine, scheduleAgent: agent)
        settings.config.schedule.enabled = true
        settings.config.schedule.intervalHours = 96

        await settings.save()

        #expect(await agent.syncCalls == [settings.config.schedule])
        #expect(settings.scheduleAgentState == .active)
        #expect(engine.saveConfigRequests.count == 1)
    }

    @Test func runOnceRefreshesPendingPlanAndNotifiesOverview() async {
        let engine = FakeEngine()
        let plan = freshPlan()
        engine.setPendingPlan(plan)
        let agent = FakeScheduleAgent()
        var received: PendingPlanSnapshot?
        var callbackCount = 0
        let settings = SettingsModel(
            engine: engine,
            scheduleAgent: agent,
            onPendingPlanChanged: { snapshot in
                received = snapshot
                callbackCount += 1
            }
        )

        await settings.runOnceNow()

        #expect(await agent.runCount == 1)
        #expect(settings.pendingPlan == plan)
        #expect(received == plan)
        #expect(callbackCount == 1)
    }
}
