import Foundation
import RinseContract
import Testing

@testable import RinseUI

/// 内存释放子页：只读分层、无损缓存回收闭环与诚实前后对比。
@MainActor
@Suite struct MemoryDrainModelTests {
    private let engine = FakeEngine()
    private let system = FakeMemoryDrainSystemService()

    private func makeReadyModel(
        groups: [MemoryProcessGroup] = MemoryDrainFixtures.standardGroups
    ) async -> MemoryDrainModel {
        engine.setMemoryDrainResult(
            .success(MemoryDrainFixtures.report(groups: groups))
        )
        engine.setStatusResult(.success(MemoryDrainFixtures.status(memory: MemoryDrainFixtures.memory())))
        let model = MemoryDrainModel(engine: engine, system: system)
        await model.load()
        return model
    }

    @Test func readOnlyLayersExposeAppsAndProtectedGroups() async {
        let model = await makeReadyModel()

        #expect(model.phase == .ready)
        #expect(
            model.appGroups.map(\.name) == [
                "Recommended", "Windowed", "Frontmost", "CPUBusy", "IOBusy",
            ]
        )
        #expect(model.appGroups.allSatisfy { !$0.protected })
        #expect(model.protectedGroups.map(\.name) == ["WindowServer"])
    }

    @Test func resettableSubprocessesMergeChildrenAndLargeStandaloneServices() async {
        let model = await makeReadyModel()
        let targets = model.resettableSubprocesses

        #expect(targets.map(\.name) == ["gopls", "Renderer"])
        #expect(targets.map(\.pid) == [700, 101])
        #expect(targets[0].parentName == nil)
        #expect(targets[0].parentBundlePath == nil, "独立后台服务没有宿主应用路径")
        #expect(targets[1].parentName == "Recommended")
        #expect(
            targets[1].parentBundlePath == "/Applications/Recommended.app",
            "应用子进程应携带宿主应用路径"
        )
        #expect(!targets.contains { $0.name == "ProtectedHelper" }, "受保护分组的子进程不能进入清单")
        #expect(!targets.contains { $0.name == "Small" }, "小于 256 MB 的独立进程不展示")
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

    @Test func loadIsIgnoredWhileSubprocessResetIsInFlight() async {
        let model = await makeReadyModel()
        guard let target = model.resettableSubprocesses.first else {
            Issue.record("夹具里应有可重置子进程")
            return
        }
        let originalAppBytes = model.snapshot?.memory.appBytes
        system.resetDelay = .milliseconds(120)
        engine.setMemoryDrainResult(
            .success(
                MemoryDrainFixtures.report(
                    memory: MemoryDrainFixtures.memory(app: 7_000 * MemoryDrainFixtures.mb),
                    groups: []
                )
            )
        )

        let resetTask = Task { await model.resetSubprocess(target) }
        try? await Task.sleep(for: .milliseconds(20))
        #expect(model.isBusy)

        await model.load()

        #expect(model.phase == .ready)
        #expect(model.snapshot?.memory.appBytes == originalAppBytes)
        await resetTask.value
        #expect(model.snapshot?.memory.appBytes == 7_000 * MemoryDrainFixtures.mb)
        #expect(model.appGroups.isEmpty)
    }

    @Test func resetSubprocessRefreshesSnapshotWithoutChangingPhase() async {
        let model = await makeReadyModel()
        guard let target = model.resettableSubprocesses.first else {
            Issue.record("夹具里应有可重置子进程")
            return
        }
        engine.setMemoryDrainResult(
            .success(
                MemoryDrainFixtures.report(
                    memory: MemoryDrainFixtures.memory(fileCache: 1_500 * MemoryDrainFixtures.mb),
                    groups: MemoryDrainFixtures.standardGroups
                )
            )
        )
        var completed = 0
        model.onCompleted = { completed += 1 }

        await model.resetSubprocess(target)

        #expect(system.resetPIDs == [target.pid])
        #expect(model.phase == .ready)
        #expect(model.resettingPID == nil)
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

    @Test func reclaimCachesRefreshesSnapshotKeepsReadyAndStoresResult() async {
        let model = await makeReadyModel()
        #expect(model.canReclaimCaches)
        engine.setMemoryDrainResult(
            .success(
                MemoryDrainFixtures.report(
                    memory: MemoryDrainFixtures.memory(
                        app: 6_000 * MemoryDrainFixtures.mb,
                        compressed: 4_000 * MemoryDrainFixtures.mb,
                        fileCache: 1_000 * MemoryDrainFixtures.mb
                    ),
                    groups: MemoryDrainFixtures.standardGroups
                )
            )
        )
        var completed = 0
        model.onCompleted = { completed += 1 }

        await model.reclaimCaches()

        #expect(system.reclaimCount == 1)
        #expect(model.phase == .ready, "结果应内联展示，不能切走列表")
        #expect(model.resetNotice == nil)
        guard let result = model.lastDrainResult else {
            Issue.record("应保留可关闭的回收结果")
            return
        }
        #expect(model.snapshot?.memory.fileCacheBytes == 1_000 * MemoryDrainFixtures.mb)
        #expect(model.snapshot?.memory.appBytes == 6_000 * MemoryDrainFixtures.mb)
        #expect(result.cacheReclaimStatus == .succeeded)
        #expect(result.usedDeltaBytes == Int64(2_000 * MemoryDrainFixtures.mb))
        #expect(result.freedUsedBytes == 2_000 * MemoryDrainFixtures.mb)
        #expect(result.fileCacheDeltaBytes == Int64(2_000 * MemoryDrainFixtures.mb))
        #expect(completed == 1, "完成后必须触发系统读数刷新")
    }

    @Test func dismissDrainResultClearsOnlyTheBanner() async {
        let model = await makeReadyModel()

        await model.reclaimCaches()
        #expect(model.lastDrainResult != nil)
        #expect(model.phase == .ready)

        model.dismissDrainResult()

        #expect(model.lastDrainResult == nil)
        #expect(model.phase == .ready)
        #expect(model.snapshot != nil)
    }

    @Test func cancelledReclaimOnlyLeavesLightweightNotice() async {
        let model = await makeReadyModel()
        system.reclaimStatus = .cancelled
        var completed = 0
        model.onCompleted = { completed += 1 }

        await model.reclaimCaches()

        #expect(model.phase == .ready)
        #expect(model.lastDrainResult == nil, "取消授权不应生成四行对比卡")
        #expect(model.resetNotice == "已取消管理员授权，未清理缓存。")
        #expect(completed == 0, "未执行缓存回收时不应刷新首页读数")
    }

    @Test func drainResultAndResetNoticeRemainMutuallyExclusive() async {
        let model = await makeReadyModel()
        guard let target = model.resettableSubprocesses.first else {
            Issue.record("夹具里应有可重置子进程")
            return
        }

        await model.reclaimCaches()
        #expect(model.lastDrainResult != nil)
        #expect(model.resetNotice == nil)

        await model.resetSubprocess(target)
        #expect(model.lastDrainResult == nil, "重置提示出现时应清掉回收横幅")
        #expect(model.resetNotice != nil)

        await model.reclaimCaches()
        #expect(model.lastDrainResult != nil, "回收结果出现时应清掉重置提示")
        #expect(model.resetNotice == nil)
    }

    @Test func failedReclaimIsReportedHonestly() async {
        let model = await makeReadyModel()
        system.reclaimStatus = .failed("权限被拒绝")

        await model.reclaimCaches()

        #expect(model.phase == .ready)
        guard let result = model.lastDrainResult else {
            Issue.record("应保留可关闭的回收结果")
            return
        }
        #expect(result.cacheReclaimStatus == .failed("权限被拒绝"))
        #expect(result.fileCacheDeltaBytes == 0)
    }

    @Test func risingMemoryNeverFabricatesFreedBytes() async {
        let model = await makeReadyModel()
        engine.setMemoryDrainResult(
            .success(
                MemoryDrainFixtures.report(
                    memory: MemoryDrainFixtures.memory(app: 9_000 * MemoryDrainFixtures.mb),
                    groups: MemoryDrainFixtures.standardGroups
                )
            )
        )

        await model.reclaimCaches()

        #expect(model.phase == .ready)
        guard let result = model.lastDrainResult else {
            Issue.record("应保留可关闭的回收结果")
            return
        }
        #expect(result.freedUsedBytes == 0)
        #expect(result.usedDeltaBytes == -1_000 * Int64(MemoryDrainFixtures.mb))
    }

    @Test func snapshotRefreshFailureKeepsReadyAndExplainsWithoutFakeResult() async {
        let model = await makeReadyModel()
        engine.setMemoryDrainResult(.failure(FakeEngineFailure("刷新失败")))
        var completed = 0
        model.onCompleted = { completed += 1 }

        await model.reclaimCaches()

        #expect(model.phase == .ready)
        #expect(model.lastDrainResult == nil)
        #expect(model.resetNotice?.contains("刷新快照失败") == true)
        #expect(completed == 1)
    }

    @Test func loadFailureIsSurfaced() async {
        engine.setMemoryDrainResult(.failure(FakeEngineFailure("快照读取失败")))
        let model = MemoryDrainModel(engine: engine, system: system)
        await model.load()
        #expect(model.phase == .failed("快照读取失败"))
    }
}
