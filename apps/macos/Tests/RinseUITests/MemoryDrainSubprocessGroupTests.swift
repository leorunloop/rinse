import Foundation
import RinseContract
import Testing

@testable import RinseUI

/// 子进程分组、批量重置与互斥守卫。
@MainActor
@Suite struct MemoryDrainSubprocessGroupTests {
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

    @Test func subprocessGroupsMergeByHostAndSortTargetsByFootprintThenPID() async {
        let multi = MemoryDrainFixtures.group(
            id: "app:multi",
            name: "Multi",
            pid: 600,
            footprintMB: 900,
            children: [
                MemoryDrainFixtures.child(pid: 603, name: "GPU", footprintMB: 80),
                MemoryDrainFixtures.child(pid: 601, name: "Renderer", footprintMB: 600),
                MemoryDrainFixtures.child(pid: 602, name: "Worker", footprintMB: 600),
            ]
        )
        let single = MemoryDrainFixtures.group(
            id: "app:single",
            name: "Single",
            pid: 610,
            footprintMB: 400,
            children: [
                MemoryDrainFixtures.child(pid: 611, name: "Helper", footprintMB: 300)
            ]
        )
        let service = MemoryDrainFixtures.group(
            id: "proc:service",
            name: "helperd",
            pid: 700,
            footprintMB: 700,
            kind: .standaloneProcess
        )
        engine.setMemoryDrainResult(
            .success(
                MemoryDrainFixtures.report(groups: [multi, single, service])
            )
        )
        let model = MemoryDrainModel(engine: engine, system: system)
        await model.load()

        let groups = model.subprocessGroups
        #expect(groups.map(\.id) == ["/Applications/Multi.app", "pid:700", "/Applications/Single.app"])
        #expect(groups[0].displayName == "Multi")
        #expect(groups[0].targets.map(\.name) == ["Renderer", "Worker", "GPU"])
        #expect(groups[0].targets.map(\.pid) == [601, 602, 603])
        #expect(groups[0].totalFootprintBytes == 1_280 * MemoryDrainFixtures.mb)
    }

    @Test func subprocessGroupsKeepSingleAppsAndStandaloneServicesSeparate() async {
        let model = await makeReadyModel()
        let groups = model.subprocessGroups

        #expect(groups.count == 2)
        #expect(groups[0].id == "pid:700")
        #expect(groups[0].displayName == "gopls")
        #expect(groups[0].bundlePath == nil)
        #expect(groups[0].targets.count == 1)
        #expect(groups[0].totalFootprintBytes == 800 * MemoryDrainFixtures.mb)

        #expect(groups[1].id == "/Applications/Recommended.app")
        #expect(groups[1].displayName == "Recommended")
        #expect(groups[1].targets.map(\.name) == ["Renderer"])
        #expect(groups[1].totalFootprintBytes == 250 * MemoryDrainFixtures.mb)
    }

    @Test func resetSubprocessGroupRefreshesAndClearsDrainResult() async {
        let model = await makeReadyModel(groups: [MemoryDrainFixtures.multiProcessGroup])
        guard let group = model.subprocessGroups.first else {
            Issue.record("夹具里应有可批量重置的分组")
            return
        }
        await model.reclaimCaches()
        #expect(model.lastDrainResult != nil)
        engine.setMemoryDrainResult(
            .success(
                MemoryDrainFixtures.report(
                    memory: MemoryDrainFixtures.memory(fileCache: 1_500 * MemoryDrainFixtures.mb),
                    groups: [MemoryDrainFixtures.multiProcessGroup]
                )
            )
        )
        var completed = 0
        model.onCompleted = { completed += 1 }

        await model.resetSubprocessGroup(group)

        #expect(system.resetPIDs == [601, 602, 603])
        #expect(model.lastDrainResult == nil)
        #expect(model.resetNotice == "已重置 Multi 的 3 个后台进程，内存读数已刷新。")
        #expect(model.snapshot?.memory.fileCacheBytes == 1_500 * MemoryDrainFixtures.mb)
        #expect(completed == 1)
    }

    @Test func resetSubprocessGroupReportsPartialFailureAndStillRefreshes() async {
        let model = await makeReadyModel(groups: [MemoryDrainFixtures.multiProcessGroup])
        guard let group = model.subprocessGroups.first else {
            Issue.record("夹具里应有可批量重置的分组")
            return
        }
        system.resetStatusesByPID = [602: .failed("无权限")]
        var completed = 0
        model.onCompleted = { completed += 1 }

        await model.resetSubprocessGroup(group)

        #expect(system.resetPIDs == [601, 602, 603])
        #expect(model.resetNotice == "已重置 Multi 的 2/3 个后台进程，1 个失败。")
        #expect(completed == 1)
    }

    @Test func resetSubprocessGroupReportsAllFailuresWithoutRefresh() async {
        let model = await makeReadyModel(groups: [MemoryDrainFixtures.multiProcessGroup])
        guard let group = model.subprocessGroups.first else {
            Issue.record("夹具里应有可批量重置的分组")
            return
        }
        for target in group.targets {
            system.resetStatusesByPID[target.pid] = .failed("无权限")
        }
        engine.setMemoryDrainResult(
            .success(
                MemoryDrainFixtures.report(
                    memory: MemoryDrainFixtures.memory(fileCache: 1_500 * MemoryDrainFixtures.mb),
                    groups: [MemoryDrainFixtures.multiProcessGroup]
                )
            )
        )
        var completed = 0
        model.onCompleted = { completed += 1 }

        await model.resetSubprocessGroup(group)

        #expect(model.resetNotice == "重置 Multi 的后台进程失败。")
        #expect(model.snapshot?.memory.fileCacheBytes == 3_000 * MemoryDrainFixtures.mb)
        #expect(completed == 0)
    }

    @Test func subprocessResetsRemainMutuallyExclusive() async {
        let model = await makeReadyModel(groups: [MemoryDrainFixtures.multiProcessGroup])
        guard let group = model.subprocessGroups.first else {
            Issue.record("夹具里应有可批量重置的分组")
            return
        }
        system.resetDelay = .milliseconds(80)
        let groupTask = Task { await model.resetSubprocessGroup(group) }
        try? await Task.sleep(for: .milliseconds(20))
        #expect(!model.canReclaimCaches)
        await model.resetSubprocess(group.targets[0])
        await groupTask.value
        #expect(system.resetPIDs.count == 3)

        let singleTask = Task { await model.resetSubprocess(group.targets[0]) }
        try? await Task.sleep(for: .milliseconds(20))
        await model.resetSubprocessGroup(group)
        await singleTask.value
        #expect(system.resetPIDs.count == 4)
    }
}
