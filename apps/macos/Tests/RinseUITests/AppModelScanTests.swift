import Testing

@testable import RinseContract
@testable import RinseUI

/// 扫描：请求里带什么、成败之后界面处于什么状态。
@MainActor
@Suite struct AppModelScanTests {
    private let engine = FakeEngine()

    @Test func scanningUsesTheHomeTheEngineReportedAndTheChosenPanel() async {
        let model = AppModel(engine: engine)
        engine.setSampleResult(.success(.fixture(home: "/Users/bob")))
        await model.sampleOnce()
        model.panel = .heavy

        await model.scan()

        #expect(engine.scanRequests == [ScanRequest(home: "/Users/bob", panel: .heavy)])
        #expect(engine.statusCallCount == 0, "已经知道扫描根时不必再读一次")
    }

    @Test func scanningBeforeAnyReadingAsksTheEngineForTheHome() async {
        let model = AppModel(engine: engine)
        engine.setStatusResult(.success(.fixture(home: "/Users/carol")))

        await model.scan()

        #expect(engine.scanRequests.map(\.home) == ["/Users/carol"])
        #expect(model.scanPhase == .done)
    }

    @Test func aScanFailsWithTheReasonWhenTheHomeCannotBeRead() async {
        let model = AppModel(engine: engine)
        engine.setStatusResult(.failure(FakeEngineFailure("读不到系统状态")))

        await model.scan()

        #expect(model.scanPhase == .failed("读不到系统状态"))
        #expect(engine.scanRequests.isEmpty, "不知道扫描范围就不该开始扫描")
    }

    @Test func aSuccessfulScanKeepsThePlanItsHomeAndTheSelectedIDs() async throws {
        let model = AppModel(engine: engine)
        let plan = Plan.fixture(
            findings: [.fixture(id: "a"), .fixture(id: "b")],
            selectedIDs: ["b"],
            reclaimableBytes: 5_000_000
        )
        engine.setScanResult(.success(plan))

        await model.scan()

        #expect(model.scanPhase == .done)
        let scan = try #require(model.lastScan)
        #expect(scan.plan == plan)
        #expect(scan.home == "/Users/alice")
        #expect(scan.selectedFindingIDs == ["b"])
    }

    @Test func aFailedRescanKeepsThePreviousResult() async {
        let model = AppModel(engine: engine)
        await model.scan()
        let previous = model.lastScan
        #expect(previous != nil)

        engine.setScanResult(.failure(FakeEngineFailure("扫描中断")))
        await model.scan()

        #expect(model.scanPhase == .failed("扫描中断"))
        #expect(model.lastScan == previous)
    }

    @Test(.timeLimit(.minutes(1)))
    func aSecondScanIsIgnoredWhileOneIsRunning() async {
        let model = AppModel(engine: engine)
        engine.holdScans()

        let running = Task { await model.scan() }
        while !engine.hasHeldScan {
            await Task.yield()
        }
        #expect(model.scanPhase == .scanning)

        await model.scan()
        #expect(engine.scanRequests.count == 1, "扫描中再点一次不该发起第二次扫描")

        engine.releaseHeldScan()
        await running.value
        #expect(model.scanPhase == .done)
    }

    @Test(.timeLimit(.minutes(1)))
    func thePanelChosenWhenTheScanStartedIsTheOneSent() async {
        let model = AppModel(engine: engine)
        engine.holdScans()
        model.panel = .quick

        let running = Task { await model.scan() }
        while !engine.hasHeldScan {
            await Task.yield()
        }
        // 扫描途中改选档位，只影响下一次。
        model.panel = .delicate
        engine.releaseHeldScan()
        await running.value

        #expect(engine.scanRequests.map(\.panel) == [.quick])
    }
}
