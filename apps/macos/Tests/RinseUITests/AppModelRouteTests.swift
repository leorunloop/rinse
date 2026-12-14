import Testing

@testable import RinseContract
@testable import RinseUI

/// 首页与独立扫描页的路由流转：开始扫描切页、中途返回后台续扫、再切回不重扫、直达上次结果。
@MainActor
@Suite struct AppModelRouteTests {
    private let engine = FakeEngine()

    @Test func startOrOpenScanSwitchesToScanRouteAndRunsScan() async {
        let model = AppModel(engine: engine)
        #expect(model.route == .overview)

        await model.startOrOpenScan()

        #expect(model.route == .scan)
        #expect(model.scanPhase == .done)
        #expect(model.scanStartedAt == nil)
        #expect(engine.scanRequests.count == 1)
    }

    @Test(.timeLimit(.minutes(1)))
    func returningToOverviewMidScanKeepsScanningAndReenteringDoesNotDuplicate() async {
        let model = AppModel(engine: engine)
        engine.holdScans()

        let running = Task { await model.startOrOpenScan() }
        while !engine.hasHeldScan {
            await Task.yield()
        }
        #expect(model.route == .scan)
        #expect(model.scanPhase == .scanning)
        #expect(model.scanStartedAt != nil)

        // D1：扫描中途返回概览，后台扫描继续执行。
        model.openOverview()
        #expect(model.route == .overview)
        #expect(model.scanPhase == .scanning)

        // 首页再次点击进行中按钮切回扫描页，不重复触发第二次扫描。
        await model.startOrOpenScan()
        #expect(model.route == .scan)
        #expect(model.scanPhase == .scanning)
        #expect(engine.scanRequests.count == 1)

        engine.releaseHeldScan()
        await running.value
        #expect(model.scanPhase == .done)
        #expect(model.scanStartedAt == nil)
    }

    @Test func openScanResultsEntersScanRouteWithoutTriggeringNewScan() async {
        let model = AppModel(engine: engine)
        await model.scan()
        #expect(engine.scanRequests.count == 1)
        #expect(model.route == .overview)

        model.openScanResults()

        #expect(model.route == .scan)
        #expect(model.scanPhase == .done)
        #expect(model.lastScan != nil)
        #expect(engine.scanRequests.count == 1)
    }

    @Test func openSpaceEntersSpaceRouteWithoutStartingAScan() {
        let model = AppModel(engine: engine)

        model.openSpace()

        #expect(model.route == .space)
        #expect(!model.isShowingMemoryDrain)
    }

    @Test func incompatibleEngineDoesNotEnterScanViaStartOrOpenScan() async {
        let incompatibleEngine = FakeEngine(incompatibility: FakeEngineFailure("ABI 不匹配"))
        let model = AppModel(engine: incompatibleEngine)

        await model.startOrOpenScan()

        #expect(model.route == .overview)
        #expect(model.scanPhase == .idle)
        #expect(incompatibleEngine.scanRequests.isEmpty)
    }

    @Test func openMemoryDrainForcesOverviewAndCloseReturnsToDashboard() {
        let model = AppModel(engine: engine)
        model.openScanResults()
        #expect(model.route == .scan)

        model.openMemoryDrain()

        #expect(model.route == .overview)
        #expect(model.isShowingMemoryDrain)

        model.closeMemoryDrain()

        #expect(model.route == .overview)
        #expect(!model.isShowingMemoryDrain)
    }

    @Test func anyTopLevelTabLeavesMemoryDrainSubpage() {
        let model = AppModel(engine: engine)

        model.openMemoryDrain()
        model.openOverview()
        #expect(!model.isShowingMemoryDrain)
        #expect(model.route == .overview)

        model.openMemoryDrain()
        model.openScanResults()
        #expect(!model.isShowingMemoryDrain)
        #expect(model.route == .scan)

        model.openMemoryDrain()
        model.openUninstall()
        #expect(!model.isShowingMemoryDrain)
        #expect(model.route == .uninstall)
    }
}
