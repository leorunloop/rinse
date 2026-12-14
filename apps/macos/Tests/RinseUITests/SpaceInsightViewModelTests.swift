import Testing

@testable import RinseContract
@testable import RinseUI

/// 空间诊断与快照在扫描生命周期中的加载与刷新。
@MainActor
@Suite struct SpaceInsightViewModelTests {
    private let engine = MockSpaceEngine()

    @Test func completedScanLoadsInsightAndSnapshots() async {
        let model = SpaceViewModel(engine: engine)

        await model.startScan()

        #expect(model.insightReport?.headline == "Home 是当前最大占用")
        #expect(model.snapshotReport?.snapshots.count == 1)
        #expect(await engine.insightCallCount == 1)
        #expect(await engine.snapshotCallCount == 1)
    }

    @Test func rescanAndCancelClearInsightState() async {
        let model = SpaceViewModel(engine: engine)
        await model.startScan()
        model.isShowingSnapshotsSheet = true

        await model.cancelScan()

        #expect(model.insightReport == nil)
        #expect(model.snapshotReport == nil)
        #expect(!model.isShowingSnapshotsSheet)
    }

    @Test func applyingStagingRefreshesInsight() async {
        let model = SpaceViewModel(engine: engine)
        await model.startScan()
        guard let archive = model.entries.first(where: { $0.kind == .file }) else {
            Issue.record("根目录应包含 Archive.zip")
            return
        }
        model.toggleStage(archive)
        let before = await engine.insightCallCount

        await model.applyStaged()

        #expect(await engine.insightCallCount > before)
        #expect(model.insightReport != nil)
    }
}

extension MockSpaceEngine {
    func listSpaceSnapshots(
        sessionId: String?,
        mountPoint: String?
    ) async throws -> SpaceSnapshotReport {
        snapshotCallCount += 1
        return SpaceSnapshotReport(
            mountPoint: mountPoint ?? "/",
            apfsSupported: true,
            snapshots: [
                SpaceApfsSnapshot(
                    name: "com.apple.TimeMachine.2026-12-13-120000.local",
                    uuid: "SNAPSHOT-UUID",
                    xid: 42,
                    createdUnix: 1_797_163_200,
                    purgeable: true,
                    kind: .timeMachine,
                    kindLabel: "Time Machine",
                    referenceCommand: "tmutil deletelocalsnapshots 2026-12-13-120000"
                )
            ],
            note: nil
        )
    }

    func getSpaceInsight(sessionId: String) async throws -> SpaceInsightReport {
        insightCallCount += 1
        return SpaceInsightReport(
            policy: "heuristic",
            headline: "Home 是当前最大占用",
            notes: ["按已扫描的顶层目录体积归因。", "APFS Clone 不重复计入可回收空间。"]
        )
    }
}

extension FakeEngine {
    func listSpaceSnapshots(
        sessionId: String?,
        mountPoint: String?
    ) async throws -> SpaceSnapshotReport {
        throw FakeEngineFailure("未配置本地快照")
    }

    func getSpaceInsight(sessionId: String) async throws -> SpaceInsightReport {
        throw FakeEngineFailure("未配置空间诊断")
    }
}
