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

    @Test func diagnosticHeadlineMatchesWindowAwareRecommendedGroups() async {
        let model = await makeReadyModel()
        guard let memory = model.snapshot?.memory else {
            Issue.record("应有内存快照")
            return
        }
        let recommendedCount = model.recommendedGroups.count
        let totalBytes = model.recommendedGroups.reduce(0) {
            $0 + $1.footprintBytes
        }
        let expected =
            "当前已用 \(DisplayFormat.percent(memory.usedPercent))（内存压力正常），\(recommendedCount) 个无窗口后台应用合计 "
            + "\(DisplayFormat.byteCount(totalBytes))；现在释放只是腾出余量，并非必须。"
        #expect(model.diagnosticHeadline == expected)

        let windowed = MemoryDrainFixtures.group(
            id: "app:visible",
            name: "Visible",
            pid: 200,
            footprintMB: 500
        )
        engine.setMemoryDrainResult(
            .success(MemoryDrainFixtures.report(groups: [windowed]))
        )
        system.occupancy = [
            200: RunningAppOccupancy(
                pid: 200,
                bundleID: "com.example.Visible",
                isRegularApp: true,
                isActiveFrontmost: false,
                isHidden: false,
                hasVisibleWindow: true
            )
        ]
        let windowedModel = MemoryDrainModel(engine: engine, system: system)
        await windowedModel.load()

        #expect(windowedModel.recommendedGroups.isEmpty)
        #expect(windowedModel.snapshot?.advice.recommendedGroupIDs == ["app:visible"])
        #expect(
            windowedModel.diagnosticHeadline?.contains("没有可安全释放的无窗口后台应用") == true
        )
    }

    @Test func standaloneMultiProcessUsesPerPIDFootprint() async {
        let small = MemoryDrainFixtures.group(
            id: "proc:node-small",
            name: "node",
            pid: 900,
            footprintMB: 310,
            kind: .standaloneProcess,
            children: [
                MemoryDrainFixtures.child(pid: 901, name: "node", footprintMB: 100),
                MemoryDrainFixtures.child(pid: 902, name: "node", footprintMB: 90),
            ]
        )
        engine.setMemoryDrainResult(
            .success(MemoryDrainFixtures.report(groups: [small]))
        )
        system.occupancy = [:]
        let model = MemoryDrainModel(engine: engine, system: system)
        await model.load()
        #expect(model.resettableSubprocesses.isEmpty)

        let large = MemoryDrainFixtures.group(
            id: "proc:node-large",
            name: "node",
            pid: 900,
            footprintMB: 680,
            kind: .standaloneProcess,
            children: [
                MemoryDrainFixtures.child(pid: 901, name: "node", footprintMB: 280),
                MemoryDrainFixtures.child(pid: 902, name: "node", footprintMB: 100),
            ]
        )
        engine.setMemoryDrainResult(
            .success(MemoryDrainFixtures.report(groups: [large]))
        )
        await model.load()
        let targets = model.resettableSubprocesses

        #expect(targets.count == 2)
        #expect(targets.map(\.pid) == [900, 901])
        #expect(targets[0].footprintBytes == 300 * MemoryDrainFixtures.mb)
        #expect(targets[1].footprintBytes == 280 * MemoryDrainFixtures.mb)
        #expect(targets.allSatisfy { $0.parentName == nil })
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

    @Test func resettableSubprocessesMergeChildrenAndLargeStandaloneServices() async {
        let model = await makeReadyModel()
        let targets = model.resettableSubprocesses

        #expect(targets.map(\.name) == ["gopls", "Renderer"])
        #expect(targets.map(\.pid) == [700, 101])
        #expect(targets[0].parentName == nil)
        #expect(targets[1].parentName == "Recommended")
        #expect(!targets.contains { $0.name == "ProtectedHelper" }, "受保护分组的子进程不能进入清单")
        #expect(!targets.contains { $0.name == "Small" }, "小于 256 MB 的独立进程不展示")
    }

    @Test func resettingSubprocessRefreshesInPlaceAndPreservesChoices() async {
        let model = await makeReadyModel()
        guard let target = model.resettableSubprocesses.first else {
            Issue.record("夹具里应有可重置子进程")
            return
        }
        model.selectAllRecommended()
        model.includeSystemCacheReclaim = true
        var completed = 0
        model.onCompleted = { completed += 1 }

        await model.resetSubprocess(target)

        #expect(system.resetPIDs == [target.pid])
        #expect(model.phase == .ready)
        #expect(model.resettingPID == nil)
        #expect(model.selectedGroupIDs == ["app:recommended"])
        #expect(model.includeSystemCacheReclaim)
        #expect(model.resetNotice?.contains(target.name) == true)
        #expect(completed == 1, "重置成功后应刷新首页读数")
    }

    @Test func resetSnapshotFailureKeepsReadyAndDoesNotClaimRefresh() async {
        let model = await makeReadyModel()
        guard let target = model.resettableSubprocesses.first else {
            Issue.record("夹具里应有可重置子进程")
            return
        }
        engine.setMemoryDrainResult(.failure(FakeEngineFailure("快照读取失败")))
        var completed = 0
        model.onCompleted = { completed += 1 }

        await model.resetSubprocess(target)

        #expect(model.phase == .ready)
        #expect(model.resettingPID == nil)
        #expect(model.resetNotice?.contains("刷新快照失败") == true)
        #expect(completed == 0, "快照未刷新时不得误报首页已更新")
    }

    @Test func resetFailureIsSurfacedWithoutLeavingReadyState() async {
        let model = await makeReadyModel()
        guard let target = model.resettableSubprocesses.first else {
            Issue.record("夹具里应有可重置子进程")
            return
        }
        system.resetStatus = .failed("无权限")

        await model.resetSubprocess(target)

        #expect(model.phase == .ready)
        #expect(model.resetNotice?.contains("无权限") == true)
        #expect(system.resetPIDs == [target.pid])
    }

    @Test func systemCacheOnlyExecutionRunsReclaimAndShowsFileCacheDelta() async {
        let model = await makeReadyModel()
        model.includeSystemCacheReclaim = true
        system.reclaimStatus = .succeeded
        engine.setStatusResult(
            .success(
                MemoryDrainFixtures.status(
                    memory: MemoryDrainFixtures.memory(fileCache: 1_000 * MemoryDrainFixtures.mb)
                )
            )
        )

        #expect(model.canExecuteDrain)
        await model.executeDrain()

        #expect(system.quitTargets.isEmpty)
        #expect(system.reclaimCount == 1)
        guard case .completed(let result) = model.phase else {
            Issue.record("应进入完成态，实际：\(model.phase)")
            return
        }
        #expect(result.cacheReclaimStatus == .succeeded)
        #expect(result.outcomes.isEmpty)
        #expect(result.fileCacheDeltaBytes == Int64(2_000 * MemoryDrainFixtures.mb))
    }

    @Test func bothAppsAndSystemCacheAreReportedTogether() async {
        let model = await makeReadyModel()
        model.selectAllRecommended()
        model.includeSystemCacheReclaim = true
        engine.setStatusResult(
            .success(
                MemoryDrainFixtures.status(
                    memory: MemoryDrainFixtures.memory(
                        app: 6_000 * MemoryDrainFixtures.mb,
                        fileCache: 1_000 * MemoryDrainFixtures.mb
                    )
                )
            )
        )

        await model.executeDrain()

        #expect(system.quitTargets.count == 1)
        #expect(system.reclaimCount == 1)
        guard case .completed(let result) = model.phase else {
            Issue.record("应进入完成态")
            return
        }
        #expect(result.outcomes.count == 1)
        #expect(result.cacheReclaimStatus == .succeeded)
        #expect(result.fileCacheDeltaBytes == Int64(2_000 * MemoryDrainFixtures.mb))
    }

    @Test func cancelledReclaimIsSurfacedHonestly() async {
        let model = await makeReadyModel()
        model.includeSystemCacheReclaim = true
        system.reclaimStatus = .cancelled

        await model.executeDrain()

        guard case .completed(let result) = model.phase else {
            Issue.record("应进入完成态")
            return
        }
        #expect(result.cacheReclaimStatus == .cancelled)
        #expect(result.fileCacheDeltaBytes == 0)
    }

    @Test func failedReclaimIsReportedHonestly() async {
        let model = await makeReadyModel()
        model.includeSystemCacheReclaim = true
        system.reclaimStatus = .failed("权限被拒绝")

        await model.executeDrain()

        guard case .completed(let result) = model.phase else {
            Issue.record("应进入完成态")
            return
        }
        #expect(result.cacheReclaimStatus == .failed("权限被拒绝"))
        #expect(result.outcomes.isEmpty)
    }

    @Test func loadingAgainClearsTheSystemCacheChoice() async {
        let model = await makeReadyModel()
        model.includeSystemCacheReclaim = true

        await model.load()

        #expect(!model.includeSystemCacheReclaim)
    }

    @Test func loadFailureIsSurfaced() async {
        engine.setMemoryDrainResult(.failure(FakeEngineFailure("快照读取失败")))
        let model = MemoryDrainModel(engine: engine, system: system)
        await model.load()
        #expect(model.phase == .failed("快照读取失败"))
    }
}
