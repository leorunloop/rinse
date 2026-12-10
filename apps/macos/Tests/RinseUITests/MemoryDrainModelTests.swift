import Foundation
import RinseContract
import Testing

@testable import RinseUI

/// 内存释放浮层：分层、勾选护栏、温和退出闭环与诚实前后对比。
@MainActor
@Suite struct MemoryDrainModelTests {
    private let engine = FakeEngine()
    private let system = FakeMemoryDrainSystemService()

    private func makeReadyModel() async -> MemoryDrainModel {
        engine.setMemoryDrainResult(
            .success(
                MemoryDrainFixtures.report(groups: MemoryDrainFixtures.standardGroups)
            )
        )
        engine.setStatusResult(.success(MemoryDrainFixtures.status(memory: MemoryDrainFixtures.memory())))
        system.occupancy = MemoryDrainFixtures.standardOccupancy
        let model = MemoryDrainModel(engine: engine, system: system)
        await model.load()
        return model
    }

    @Test func classificationSplitsRecommendedOptionalAndProtected() async {
        let model = await makeReadyModel()

        #expect(model.phase == .ready)
        #expect(model.recommendedGroups.map(\.name) == ["Recommended"])
        #expect(Set(model.optionalGroups.map(\.name)) == ["Windowed", "Frontmost", "CPUBusy", "IOBusy"])
        #expect(model.protectedGroups.map(\.name) == ["WindowServer"])
        #expect(model.selectedGroupIDs.isEmpty, "打开浮层默认不勾任何应用")
    }

    @Test func optionalReasonsExplainWhyNotRecommended() async {
        let model = await makeReadyModel()
        let reasons = Dictionary(
            uniqueKeysWithValues: model.optionalGroups.map { ($0.name, model.optionalReason(for: $0)) }
        )
        #expect(reasons["Windowed"] == "有打开窗口")
        #expect(reasons["Frontmost"] == "当前前台")
        #expect(reasons["CPUBusy"] == "高占用活跃中")
        #expect(reasons["IOBusy"] == "磁盘 I/O 活跃中")
    }

    @Test func protectedGroupsCannotBeSelected() async {
        let model = await makeReadyModel()
        let protected = model.protectedGroups[0]
        model.toggleSelection(protected)
        #expect(model.selectedGroupIDs.isEmpty)
        #expect(model.selectedGroups.isEmpty)
    }

    @Test func selectAllRecommendedOnlySelectsRecommended() async {
        let model = await makeReadyModel()
        model.selectAllRecommended()
        #expect(model.selectedGroupIDs == ["app:recommended"])
        #expect(model.selectedFootprintBytes == 500 * MemoryDrainFixtures.mb)
    }

    @Test func deselectingRecommendedKeepsManualSelections() async {
        let model = await makeReadyModel()
        model.selectAllRecommended()
        guard let optional = model.optionalGroups.first(where: { $0.name == "Windowed" }) else {
            Issue.record("夹具里应有 Windowed")
            return
        }
        model.toggleSelection(optional)
        model.deselectAllRecommended()
        #expect(model.selectedGroupIDs == Set([optional.id]))
        #expect(model.selectedGroups.map(\.name) == ["Windowed"])
    }

    @Test func highCPUAndHighIOTakePriorityOverVisibleWindow() async {
        let model = await makeReadyModel()
        let reasons = Dictionary(
            uniqueKeysWithValues: model.optionalGroups.map { ($0.name, model.optionalReason(for: $0)) }
        )
        #expect(reasons["CPUBusy"] == "高占用活跃中")
        #expect(reasons["IOBusy"] == "磁盘 I/O 活跃中")
    }

    @Test func executeDrainClosesTheLoopAndReportsHonestFreedBytes() async {
        let model = await makeReadyModel()
        model.selectAllRecommended()
        let target = model.recommendedGroups[0]
        system.outcomes = [
            DrainExitOutcome(
                id: target.id,
                name: target.name,
                primaryPID: target.primaryPID,
                bundleID: target.bundleID,
                footprintBytes: target.footprintBytes,
                status: .exited
            )
        ]
        // 执行后已用内存从 14 GB 降到 12 GB。
        engine.setStatusResult(
            .success(
                MemoryDrainFixtures.status(
                    memory: MemoryDrainFixtures.memory(
                        app: 6_000 * MemoryDrainFixtures.mb, compressed: 4_000 * MemoryDrainFixtures.mb)
                )
            )
        )
        var completed = 0
        model.onCompleted = { completed += 1 }

        await model.executeDrain()

        #expect(system.quitTargets.map(\.groupID) == ["app:recommended"])
        guard case .completed(let result) = model.phase else {
            Issue.record("应进入完成态，实际：\(model.phase)")
            return
        }
        #expect(result.outcomes.count == 1)
        #expect(result.freedUsedBytes == 2_000 * MemoryDrainFixtures.mb)
        #expect(result.usedDeltaBytes == Int64(2_000 * MemoryDrainFixtures.mb))
        #expect(completed == 1, "完成后必须触发系统读数刷新")
    }

    @Test func flatOrRisingMemoryNeverFabricatesFreedBytes() async {
        let model = await makeReadyModel()
        model.selectAllRecommended()
        // 执行后反而涨了 1 GB。
        engine.setStatusResult(
            .success(
                MemoryDrainFixtures.status(
                    memory: MemoryDrainFixtures.memory(app: 9_000 * MemoryDrainFixtures.mb)
                )
            )
        )
        await model.executeDrain()

        guard case .completed(let result) = model.phase else {
            Issue.record("应进入完成态")
            return
        }
        #expect(result.freedUsedBytes == 0)
        #expect(result.usedDeltaBytes == -1_000 * Int64(MemoryDrainFixtures.mb))
    }

    @Test func waitingForSaveKeepsOutcomeAndActivatesTheApp() async {
        let model = await makeReadyModel()
        model.selectAllRecommended()
        let target = model.recommendedGroups[0]
        system.outcomes = [
            DrainExitOutcome(
                id: target.id,
                name: target.name,
                primaryPID: target.primaryPID,
                bundleID: target.bundleID,
                footprintBytes: target.footprintBytes,
                status: .waitingForSave
            )
        ]

        await model.executeDrain()
        model.activateApp(pid: target.primaryPID, bundleID: target.bundleID)

        #expect(system.activated.count == 1)
        #expect(system.activated[0].0 == target.primaryPID)
        guard case .completed(let result) = model.phase else {
            Issue.record("应进入完成态")
            return
        }
        #expect(result.outcomes[0].status == .waitingForSave)
    }

    @Test func loadFailureIsSurfaced() async {
        engine.setMemoryDrainResult(.failure(FakeEngineFailure("快照读取失败")))
        let model = MemoryDrainModel(engine: engine, system: system)
        await model.load()
        #expect(model.phase == .failed("快照读取失败"))
    }
}
