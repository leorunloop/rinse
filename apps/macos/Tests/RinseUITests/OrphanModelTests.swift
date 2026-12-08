import Foundation
import RinseContract
import Testing

@testable import RinseUI

/// 孤立残留审阅状态机：默认不勾选、搜索排序、跨组统计与完整清理/回滚编排。
@MainActor
@Suite struct OrphanModelTests {
    private let engine = FakeEngine()
    private let system = FakeUninstallSystemService()

    private func makeModel() -> UninstallModel {
        UninstallModel(
            engine: engine,
            system: system,
            home: { "/Users/alice" }
        )
    }

    private func scannedModel() async -> UninstallModel {
        engine.setOrphanScanResult(.success(UninstallFixtures.orphanReport))
        let model = makeModel()
        await model.orphans.scan()
        return model
    }

    @Test func scanSelectsFirstGroupButNeverChecksAnything() async {
        let model = await scannedModel()
        #expect(model.orphanGroupCount == 3)
        #expect(model.orphans.checkedItemIDs.isEmpty)
        #expect(model.orphans.selectedGroupID == model.orphans.groups.first?.id)
        #expect(model.orphans.groups.first?.id == "orphan-old")
    }

    @Test func searchAndAllThreeSortOrdersWork() async {
        let model = await scannedModel()
        let orphans = model.orphans
        #expect(orphans.visibleGroups.map(\.inferredName) == ["Archive", "OldTool", "DemoOld"])

        orphans.sortOrder = .age
        #expect(orphans.visibleGroups.map(\.inferredName) == ["OldTool", "DemoOld", "Archive"])

        orphans.sortOrder = .name
        #expect(orphans.visibleGroups.map(\.inferredName) == ["Archive", "DemoOld", "OldTool"])

        orphans.searchText = "oldtool"
        #expect(orphans.visibleGroups.map(\.inferredName) == ["OldTool"])
        orphans.searchText = "com.example.demo"
        #expect(orphans.visibleGroups.map(\.inferredName) == ["DemoOld"])
    }

    @Test func switchingGroupsClearsHiddenSelectionAndScopeStaysCurrent() async {
        let model = await scannedModel()
        let orphans = model.orphans
        guard let old = orphans.groups.first(where: { $0.id == "orphan-old" }),
            let archive = orphans.groups.first(where: { $0.id == "orphan-archive" })
        else {
            Issue.record("夹具分组缺失")
            return
        }

        orphans.setGroup(old.id, checked: true)
        #expect(orphans.checkedCount(in: old) == old.items.count)
        #expect(orphans.checkedItems.count == 3)
        #expect(orphans.checkedBytes == 510)

        // 切换分组立即清空上一组勾选，绝不留下隐藏的跨组选择。
        orphans.select(archive)
        #expect(orphans.checkedItemIDs.isEmpty)
        #expect(orphans.checkedCount(in: old) == 0)

        orphans.setGroup(archive.id, checked: true)
        #expect(orphans.checkedItems.count == 1)
        #expect(orphans.checkedBytes == 900)

        orphans.setGroup(archive.id, checked: false)
        #expect(orphans.checkedItems.isEmpty)
        orphans.toggleItem("orphan-archive-support")
        #expect(orphans.checkedItems.count == 1)
        #expect(orphans.checkedBytes == 900)
    }

    @Test func orphanCleanupRunsSharedExecutionPipeline() async {
        let model = await scannedModel()
        let orphans = model.orphans
        guard let old = orphans.groups.first(where: { $0.id == "orphan-old" }) else { return }
        orphans.setGroup(old.id, checked: true)
        engine.setUninstallApplyResult(.success(UninstallFixtures.applyReport))
        engine.setRecordPrivilegedResult(.success(UninstallFixtures.recordedReport))
        system.setPrivilegedResult(
            PrivilegedExecutionResult(
                outcomes: [
                    PrivilegedOutcomeItem(
                        itemID: "admin",
                        path: "/Library/x",
                        status: .trashed,
                        trashedPath: "/Users/alice/.Trash/x"
                    )
                ],
                cancelled: false
            )
        )

        await model.executeOrphanCleanup()

        #expect(system.events == ["bootout", "executePrivileged", "refreshPreferences"])
        #expect(engine.uninstallEvents == ["apply", "recordPrivileged"])
        #expect(engine.uninstallApplyRequests[0].scopeLabel == "孤立残留")
        #expect(engine.uninstallApplyRequests[0].items.count == 3)
        #expect(system.bootoutPlists == ["/Users/alice/Library/LaunchAgents/com.example.oldtool.plist"])
        #expect(model.lastUninstallBatch != nil)
        if case .completed = model.executePhase {
        } else {
            Issue.record("孤立清理后应进入完成态：\(model.executePhase)")
        }
    }

    @Test func orphanRollbackUsesSharedRollbackPipelineAndRescans() async {
        let model = await scannedModel()
        guard let old = model.orphans.groups.first(where: { $0.id == "orphan-old" }) else { return }
        model.orphans.setGroup(old.id, checked: true)
        engine.setUninstallApplyResult(.success(UninstallFixtures.applyReport))
        engine.setRecordPrivilegedResult(.success(UninstallFixtures.recordedReport))
        system.setPrivilegedResult(
            PrivilegedExecutionResult(
                outcomes: [
                    PrivilegedOutcomeItem(
                        itemID: "admin",
                        path: "/Library/x",
                        status: .trashed,
                        trashedPath: "/Users/alice/.Trash/x"
                    )
                ],
                cancelled: false
            )
        )
        await model.executeOrphanCleanup()

        engine.setUninstallRollbackResult(.success(UninstallFixtures.rollbackReport))
        engine.setRecordPrivilegedRollbackResult(.success(UninstallFixtures.recordedRollbackReport))
        system.setRestoreResult(
            PrivilegedRestoreResult(
                outcomes: [
                    PrivilegedRollbackOutcomeItem(
                        itemID: "admin",
                        path: "/Library/LaunchDaemons/com.example.oldtool.plist",
                        trashedPath: "/Users/alice/.Trash/daemon.plist",
                        status: .restored
                    )
                ],
                cancelled: false
            )
        )

        await model.rollbackLastUninstall()

        #expect(engine.uninstallEvents.contains("rollback"))
        #expect(engine.uninstallEvents.contains("recordPrivilegedRollback"))
        #expect(system.events.contains("executePrivilegedRestore"))
        #expect(engine.recordPrivilegedRollbackRequests.count == 1)
        #expect(model.lastUninstallBatch == nil)
        #expect(model.orphans.checkedItemIDs.isEmpty)
        if case .rolledBack = model.executePhase {
        } else {
            Issue.record("回滚后应进入已撤销态：\(model.executePhase)")
        }
    }

    @Test func zeroTrashedOrphanCleanupLeavesNoUndoBatch() async {
        let model = await scannedModel()
        guard let old = model.orphans.groups.first(where: { $0.id == "orphan-old" }) else { return }
        model.orphans.setGroup(old.id, checked: true)
        engine.setUninstallApplyResult(.success(UninstallFixtures.emptyReport))

        await model.executeOrphanCleanup()

        #expect(model.lastUninstallBatch == nil)
        #expect(model.lastResultReport != nil)
    }
}
