import Foundation
import RinseContract
import Testing

@testable import RinseUI

/// 卸载页状态机：列表、默认勾选、两种意图、执行编排与回滚编排。
@MainActor
@Suite struct UninstallModelTests {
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
        engine.setListAppsResult(.success(UninstallFixtures.apps))
        engine.setUninstallScanResult(.success(UninstallFixtures.plan))
        let model = makeModel()
        await model.loadInstalledApps(selectFirst: false)
        guard let app = model.installedApps.first(where: { $0.name == "Demo" }) else {
            Issue.record("夹具里应有 Demo")
            return model
        }
        await model.select(app)
        return model
    }

    @Test func loadsSearchesAndSortsInstalledApps() async {
        engine.setListAppsResult(.success(UninstallFixtures.apps))
        let model = makeModel()
        await model.loadInstalledApps(selectFirst: false)

        #expect(model.appsPhase == .loaded)
        #expect(model.selectedApp == nil)
        #expect(model.scanPhase == .idle)
        #expect(model.visibleApps.map(\.name) == ["Alpha", "Zulu", "Demo"])

        model.searchText = "zulu"
        #expect(model.visibleApps.map(\.name) == ["Zulu"])

        model.searchText = ""
        model.sortOrder = .name
        #expect(model.visibleApps.map(\.name) == ["Alpha", "Demo", "Zulu"])

        model.sortOrder = .recent
        #expect(model.visibleApps.map(\.name) == ["Demo", "Alpha", "Zulu"])
    }

    @Test func defaultSelectionScansTheFirstVisibleApp() async {
        engine.setListAppsResult(.success([UninstallFixtures.apps[0]]))
        engine.setUninstallScanResult(.success(UninstallFixtures.plan))
        let model = makeModel()

        await model.loadInstalledApps()

        #expect(model.selectedApp?.name == "Demo")
        #expect(engine.uninstallScanRequests.count == 1)
        if case .done = model.scanPhase {
        } else {
            Issue.record("默认选中后应完成扫描：\(model.scanPhase)")
        }
    }

    @Test func scanSelectsOnlyStrongDefaultItems() async {
        let model = await scannedModel()
        guard case .done(let plan) = model.scanPhase else {
            Issue.record("扫描应完成")
            return
        }
        let expected = Set(plan.items.filter(\.defaultChecked).map(\.id))
        #expect(model.checkedItemIDs == expected)
        #expect(!model.checkedItemIDs.contains("weak"))
        #expect(model.checkedItemIDs.contains("bundle"))
        #expect(model.checkedItemIDs.contains("cache"))
    }

    @Test func resetDataExcludesAppBundleAndFallsBackToDefaultNonAppItems() async {
        let model = await scannedModel()
        let reset = model.items(for: .resetDataOnly)
        #expect(!reset.isEmpty)
        #expect(!reset.contains { $0.category == .appBundle })
        #expect(reset.contains { $0.id == "cache" })

        // 人为取消所有关联项：回退到默认勾选的非 .app 项。
        guard let plan = model.plan else { return }
        for item in plan.items {
            if model.checkedItemIDs.contains(item.id) {
                model.toggleItem(item.id)
            }
        }
        let fallback = model.items(for: .resetDataOnly)
        #expect(!fallback.contains { $0.category == .appBundle })
        #expect(fallback.contains { $0.id == "cache" })
    }

    @Test func executeRunsTheDocumentedSequence() async {
        let model = await scannedModel()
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

        await model.executeUninstall(intent: .fullUninstall, forceQuitProcesses: true)

        #expect(system.events == ["terminate", "bootout", "executePrivileged", "refreshPreferences"])
        #expect(engine.uninstallEvents == ["apply", "recordPrivileged"])
        #expect(system.forceQuit)
        #expect(system.bootoutPlists == ["/Users/alice/Library/LaunchAgents/com.example.demo.plist"])
        #expect(engine.uninstallApplyRequests[0].pkgReceiptIDs == ["com.example.pkg"])
        #expect(engine.recordPrivilegedRequests[0].outcomes.count == 1)
        #expect(system.preferenceDomains == ["com.example.demo"])
        #expect(model.lastUninstallBatch?.batchID == "batch-1796290805")
        if case .completed = model.executePhase {
        } else {
            Issue.record("执行后应进入完成态：\(model.executePhase)")
        }
    }

    @Test func cancelledAuthorizationIsRecordedAsSkipped() async {
        let model = await scannedModel()
        engine.setUninstallApplyResult(.success(UninstallFixtures.applyReport))
        engine.setRecordPrivilegedResult(.success(UninstallFixtures.recordedReport))
        system.setPrivilegedResult(
            PrivilegedExecutionResult(
                outcomes: [
                    PrivilegedOutcomeItem(
                        itemID: "admin",
                        path: "/Library/x",
                        status: .skipped,
                        reason: "用户取消了管理员授权"
                    )
                ],
                cancelled: true
            )
        )

        await model.executeUninstall(intent: .fullUninstall, forceQuitProcesses: false)

        let recorded = engine.recordPrivilegedRequests[0].outcomes[0]
        #expect(recorded.status == .skipped)
        #expect(recorded.reason == "用户取消了管理员授权")
        #expect(model.lastUninstallBatch != nil)
    }

    @Test func rollbackRunsDocumentedSequenceAndClearsUndo() async {
        let model = await scannedModel()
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
        await model.executeUninstall(intent: .fullUninstall, forceQuitProcesses: false)

        engine.setUninstallRollbackResult(.success(UninstallFixtures.rollbackReport))
        engine.setRecordPrivilegedRollbackResult(.success(UninstallFixtures.recordedRollbackReport))
        system.setRestoreResult(
            PrivilegedRestoreResult(
                outcomes: [
                    PrivilegedRollbackOutcomeItem(
                        itemID: "admin",
                        path: "/Library/LaunchDaemons/com.example.demo.plist",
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
        #expect(model.lastRollbackReport?.restoredCount == 2)
        if case .rolledBack = model.executePhase {
        } else {
            Issue.record("回滚后应进入已撤销态：\(model.executePhase)")
        }
    }

    @Test func zeroTrashedItemsLeaveNoUndoBatch() async {
        let model = await scannedModel()
        engine.setUninstallApplyResult(.success(UninstallFixtures.emptyReport))

        await model.executeUninstall(intent: .fullUninstall, forceQuitProcesses: false)

        #expect(model.lastUninstallBatch == nil)
        #expect(model.lastResultReport != nil)
        if case .completed(let report) = model.executePhase {
            #expect(report.trashedCount == 0)
        } else {
            Issue.record("执行后应进入完成态：\(model.executePhase)")
        }
    }

    @Test func appModelRoutesThroughThreeTopLevelPages() {
        let appModel = AppModel(engine: FakeEngine())
        appModel.openUninstall()
        #expect(appModel.route == .uninstall)
        appModel.openScanResults()
        #expect(appModel.route == .scan)
        appModel.openOverview()
        #expect(appModel.route == .overview)
    }
}
