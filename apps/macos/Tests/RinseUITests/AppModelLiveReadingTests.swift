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
        #expect(model.engineIncompatibilityMessage == "ABI 版本对不上")
        #expect(model.statusError == "ABI 版本对不上")
        #expect(model.scanPhase == .failed("ABI 版本对不上"))
    }

    @Test func cpuTrendAccumulatesAndClearsOnHideSleepOrNilSample() async {
        let model = liveModel()
        // 恢复后的第一帧丢弃，不进入趋势历史。
        await sample(model, cpu: .fixture(user: 90))
        #expect(model.cpuTrend.samples.isEmpty)
        #expect(model.cpuTrend.coveredSeconds == 0)

        await sample(model, cpu: .fixture(user: 15))
        await sample(model, cpu: .fixture(user: 25))
        #expect(model.cpuTrend.samples == [15, 25])
        #expect(model.cpuTrend.coveredSeconds == 2)

        // 瞬时刷新不动趋势历史。
        engine.setStatusResult(.success(.fixture(availableBytes: 321)))
        await model.refreshStatus()
        #expect(model.cpuTrend.samples == [15, 25])

        // 窗口隐藏清空趋势，恢复后从 0 秒重新累积。
        model.setWindowVisible(false)
        #expect(model.cpuTrend.samples.isEmpty)
        #expect(model.cpuTrend.coveredSeconds == 0)

        model.setWindowVisible(true)
        await sample(model, cpu: .fixture(user: 80))
        #expect(model.cpuTrend.samples.isEmpty, "恢复首帧应丢弃")
        await sample(model, cpu: .fixture(user: 30))
        #expect(model.cpuTrend.samples == [30])
        #expect(model.cpuTrend.coveredSeconds == 1)

        // 系统睡眠同步清空趋势。
        model.systemWillSleep()
        #expect(model.cpuTrend.samples.isEmpty)
        model.systemDidWake()
        await sample(model, cpu: .fixture(user: 70))
        await sample(model, cpu: .fixture(user: 20))
        #expect(model.cpuTrend.samples == [20])

        // 内核返回 cpu == nil 时清空趋势，绝不留旧折线。
        await sample(model, cpu: nil)
        #expect(model.cpuTrend.samples.isEmpty)
        #expect(model.cpuTrend.coveredSeconds == 0)
    }

    @Test func refreshDoesNotPolluteCPUOrNetworkTrends() async {
        let model = liveModel()
        let firstNet = NetworkStat(rxBytesPerSec: 1_200, txBytesPerSec: 400, totalRxBytes: 10_000, totalTxBytes: 2_000)
        let secondNet = NetworkStat(rxBytesPerSec: 2_500, txBytesPerSec: 800, totalRxBytes: 12_500, totalTxBytes: 2_800)

        engine.setSampleResult(.success(.fixture(cpu: .fixture(user: 90), network: firstNet)))
        await model.sampleOnce()
        engine.setSampleResult(.success(.fixture(cpu: .fixture(user: 25), network: secondNet)))
        await model.sampleOnce()

        #expect(model.cpuTrend.samples == [25])
        #expect(model.networkTrend.samples.count == 2)
        #expect(model.networkTrend.peakBytesPerSec == 2_500)

        let spikeNet = NetworkStat(
            rxBytesPerSec: 99_000, txBytesPerSec: 50_000, totalRxBytes: 90_000, totalTxBytes: 10_000)
        engine.setStatusResult(.success(.fixture(availableBytes: 321, network: spikeNet)))
        await model.refreshStatus()

        #expect(model.status?.disk.availableBytes == 321)
        #expect(model.network?.rxBytesPerSec == 99_000)
        #expect(model.cpuTrend.samples == [25], "refreshStatus() 不得修改 CPU 趋势轴")
        #expect(model.networkTrend.samples.count == 2, "refreshStatus() 不得向网络趋势轴追加异常帧")
        #expect(model.networkTrend.peakBytesPerSec == 2_500)
    }
}
