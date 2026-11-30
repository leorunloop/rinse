import Testing

@testable import RinseContract
@testable import RinseUI

/// 系统读数：读取成败、CPU 平均、刷新的开与停。
@MainActor
@Suite struct AppModelLiveReadingTests {
    private let engine = FakeEngine()

    /// 已经出现在一个可见窗口里的模型。
    private func liveModel() -> AppModel {
        let model = AppModel(engine: engine)
        model.startLiveUpdates(isWindowVisible: true)
        return model
    }

    private func sample(_ model: AppModel, cpu: CPUStat?) async {
        engine.setSampleResult(.success(.fixture(cpu: cpu)))
        await model.sampleOnce()
    }

    @Test func nothingIsShownBeforeTheFirstReading() {
        let model = AppModel(engine: engine)

        #expect(model.status == nil)
        #expect(model.statusError == nil)
        #expect(model.cpu == nil)
        #expect(!model.isLive, "界面还没出现时不该刷新")
    }

    @Test func aReadingWithoutCPUShowsTheStatusButNoCPU() async {
        let model = liveModel()

        await sample(model, cpu: nil)

        #expect(model.status == .fixture())
        #expect(model.cpu == nil, "没有采样不能显示成 0%")
    }

    @Test func cpuIsTheAverageOfTheLastThreeSamples() async throws {
        let model = liveModel()
        // 恢复刷新后的第一帧不算数（窗口长度不可控），先让它过去。
        await sample(model, cpu: .fixture(user: 99))
        #expect(model.cpu == nil)

        for user in [10.0, 20, 30] {
            await sample(model, cpu: .fixture(user: user))
        }
        #expect(try #require(model.cpu).usagePercent == 20)

        // 第四个样本把最早的 10 挤出去：(20 + 30 + 70) / 3。
        await sample(model, cpu: .fixture(user: 70))
        let average = try #require(model.cpu)
        #expect(average.usagePercent == 40)
        #expect(average.coveredSeconds == 3)
    }

    @Test func aFrameWithoutCPUClearsTheAverageInsteadOfKeepingAStaleOne() async {
        let model = liveModel()
        await sample(model, cpu: nil)
        await sample(model, cpu: .fixture(user: 50))
        #expect(model.cpu != nil)

        await sample(model, cpu: nil)

        #expect(model.cpu == nil)
    }

    @Test func aFailedReadingKeepsTheLastStatusAndExplainsItself() async {
        let model = liveModel()
        await sample(model, cpu: nil)

        engine.setSampleResult(.failure(FakeEngineFailure("内核没有响应")))
        await model.sampleOnce()

        #expect(model.status == .fixture(), "读取失败时保留上一帧")
        #expect(model.statusError == "读取系统状态失败：内核没有响应")

        await sample(model, cpu: nil)
        #expect(model.statusError == nil, "读取成功后清掉错误")
    }

    @Test func hidingTheWindowStopsUpdatesAndTheFirstFrameAfterwardsIsDiscarded() async {
        let model = liveModel()
        await sample(model, cpu: nil)
        await sample(model, cpu: .fixture(user: 50))
        #expect(model.cpu != nil)

        model.setWindowVisible(false)
        #expect(!model.isLive)
        #expect(model.cpu == nil, "停止刷新后不能留着旧的 CPU 读数")

        model.setWindowVisible(true)
        #expect(model.isLive)
        await sample(model, cpu: .fixture(user: 80))
        #expect(model.cpu == nil, "恢复后的第一帧不参与平均")
        await sample(model, cpu: .fixture(user: 40))
        #expect(model.cpu?.usagePercent == 40)
    }

    @Test func systemSleepStopsUpdatesUntilWake() {
        let model = liveModel()

        model.systemWillSleep()
        #expect(!model.isLive)

        // 睡眠期间窗口的可见性变化不该把刷新重新打开。
        model.setWindowVisible(true)
        #expect(!model.isLive)

        model.systemDidWake()
        #expect(model.isLive)
    }

    @Test func aWindowHiddenAtLaunchDoesNotStartUpdates() {
        let model = AppModel(engine: engine)

        model.startLiveUpdates(isWindowVisible: false)
        #expect(!model.isLive)

        model.setWindowVisible(true)
        #expect(model.isLive)
    }

    @Test func refreshingUpdatesTheStatusWithoutDisturbingTheCPUWindow() async {
        let model = liveModel()
        await sample(model, cpu: nil)
        await sample(model, cpu: .fixture(user: 50))
        let cpuBefore = model.cpu

        engine.setStatusResult(.success(.fixture(availableBytes: 123)))
        await model.refreshStatus()

        #expect(model.status?.disk.availableBytes == 123)
        #expect(model.cpu == cpuBefore, "补读一次不该动 CPU 的平均")
        #expect(engine.sampleCallCount == 2, "补读不走带 CPU 的采样入口")
    }

    @Test(.timeLimit(.minutes(1)))
    func liveSamplingReadsImmediatelyAndStopsWhenCancelled() async {
        let model = liveModel()

        let sampling = Task { await model.runLiveSampling() }
        // 等第一帧显示出来；此时采样任务正在等下一个间隔。
        while model.status == nil {
            await Task.yield()
        }
        sampling.cancel()
        await sampling.value

        #expect(engine.sampleCallCount == 1, "第一帧不该等满一个间隔；取消后也不再继续采样")
    }

    @Test func anIncompatibleEngineIsReportedOnceAndNeverCalled() async {
        let incompatible = FakeEngine(incompatibility: FakeEngineFailure("ABI 版本对不上"))
        let model = AppModel(engine: incompatible)
        #expect(model.statusError == "ABI 版本对不上")

        model.startLiveUpdates(isWindowVisible: true)
        #expect(!model.isLive)

        await model.sampleOnce()
        await model.refreshStatus()
        await model.scan()

        #expect(incompatible.sampleCallCount == 0)
        #expect(incompatible.statusCallCount == 0)
        #expect(incompatible.scanRequests.isEmpty)
        #expect(model.statusError == "ABI 版本对不上")
        #expect(model.scanPhase == .failed("ABI 版本对不上"))
    }
}
