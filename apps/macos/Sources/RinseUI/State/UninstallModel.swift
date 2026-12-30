import Foundation
import Observation
import RinseContract

/// 应用页的三种模式。
package enum UninstallMode: Equatable, Sendable {
    /// 已安装应用。
    case installedApps
    /// 软件更新。
    case updates
    /// 孤立残留分组审阅。
    case orphans
}

/// 应用列表排序。
package enum UninstallSortOrder: String, CaseIterable, Identifiable, Sendable {
    /// 按体积从大到小。
    case size
    /// 按名称。
    case name
    /// 按最近使用。
    case recent

    /// 菜单身份。
    package var id: String { rawValue }

    /// 菜单文案。
    package var label: String {
        switch self {
        case .size: "按体积"
        case .name: "按名称"
        case .recent: "按最近使用"
        }
    }
}

/// 用户想执行的卸载意图。
package enum UninstallIntent: Equatable, Sendable {
    /// 彻底卸载：应用本体与关联数据。
    case fullUninstall
    /// 仅重置数据：保留 `.app` 本体。
    case resetDataOnly
    /// 清理孤立残留。
    case orphanCleanup
}

/// 已安装应用列表状态。
package enum UninstallAppsPhase: Equatable, Sendable {
    /// 尚未加载。
    case idle
    /// 正在读取。
    case loading
    /// 已加载。
    case loaded
    /// 加载失败。
    case failed(String)
}

/// 单应用扫描状态。
package enum UninstallScanPhase: Equatable, Sendable {
    /// 等待选择应用。
    case idle
    /// 正在扫描。
    case scanning
    /// 扫描完成。
    case done(UninstallPlanReport)
    /// 扫描失败。
    case failed(String)
}

/// 执行/回滚状态。
package enum UninstallExecutePhase: Equatable, Sendable {
    /// 没有正在进行的操作。
    case idle
    /// 正在执行卸载。
    case executing(UninstallIntent)
    /// 执行完成。
    case completed(UninstallApplyReport)
    /// 正在回滚。
    case rollingBack
    /// 回滚完成。
    case rolledBack(UninstallRollbackReport)
    /// 执行或回滚失败。
    case failed(String)
}

/// 卸载页状态机：只依赖契约与系统服务协议，因此可以完全用内存假实现测试。
@MainActor
@Observable
package final class UninstallModel {
    /// 当前模式。
    package var mode: UninstallMode = .installedApps
    /// 孤立残留状态机。
    package let orphans: OrphanModel
    /// 第三方应用更新状态机；与 Rinse 自更新隔离。
    package let softwareUpdates: SoftwareUpdateModel
    /// 孤立残留组数。
    package var orphanGroupCount: Int { orphans.groups.count }
    /// 应用列表状态。
    package private(set) var appsPhase: UninstallAppsPhase = .idle
    /// 已安装应用。
    package private(set) var installedApps: [InstalledApp] = []
    /// 搜索文本。
    package var searchText = ""
    /// 排序方式。
    package var sortOrder: UninstallSortOrder = .size
    /// 当前选中的应用。
    package private(set) var selectedApp: InstalledApp?
    /// 扫描状态。
    package private(set) var scanPhase: UninstallScanPhase = .idle
    /// 已勾选条目 id。
    package private(set) var checkedItemIDs: Set<String> = []
    /// 执行状态。
    package private(set) var executePhase: UninstallExecutePhase = .idle
    /// 最近一次可撤销的卸载报告。
    package private(set) var lastUninstallBatch: UninstallApplyReport?
    /// 最近一次执行报告，回滚后仍保留给结果页展示。
    package private(set) var lastResultReport: UninstallApplyReport?
    /// 最近一次回滚报告。
    package private(set) var lastRollbackReport: UninstallRollbackReport?
    /// 拖入非 `.app` 时的温和提示。
    package private(set) var dropError: String?

    @ObservationIgnored private let engine: any RinseEngine
    @ObservationIgnored private let system: any UninstallSystemService
    @ObservationIgnored private let home: @Sendable () async throws -> String
    @ObservationIgnored private var lastExecutedIntent: UninstallIntent?
    /// 完成卸载/回滚后的宿主刷新回调。
    @ObservationIgnored package var onCompleted: (@MainActor () async -> Void)?

    /// 创建卸载状态机。
    package init(
        engine: any RinseEngine,
        system: any UninstallSystemService,
        home: @escaping @Sendable () async throws -> String,
        softwareUpdates: SoftwareUpdateModel? = nil
    ) {
        self.engine = engine
        self.system = system
        self.home = home
        self.softwareUpdates = softwareUpdates ?? SoftwareUpdateModel()
        orphans = OrphanModel(engine: engine, home: home)
        self.softwareUpdates.onUpgraded = { [weak self] in
            await self?.reloadInstalledApps()
        }
    }

    /// 当前扫描报告。
    package var plan: UninstallPlanReport? {
        if case .done(let report) = scanPhase { return report }
        return nil
    }

    /// 当前是否在执行或回滚。
    package var isBusy: Bool {
        switch executePhase {
        case .executing, .rollingBack: true
        default: false
        }
    }

    /// 搜索 + 排序后的应用列表。
    package var visibleApps: [InstalledApp] {
        let filtered =
            searchText.isEmpty
            ? installedApps
            : installedApps.filter {
                $0.name.localizedCaseInsensitiveContains(searchText)
                    || $0.bundleID.localizedCaseInsensitiveContains(searchText)
            }
        return filtered.sorted { lhs, rhs in
            switch sortOrder {
            case .size:
                if lhs.bundleBytes != rhs.bundleBytes { return lhs.bundleBytes > rhs.bundleBytes }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            case .name:
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            case .recent:
                let left = lhs.lastUsedUnix ?? 0
                let right = rhs.lastUsedUnix ?? 0
                if left != right { return left > right }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
        }
    }

    /// 当前勾选的条目。
    package var checkedItems: [UninstallItem] {
        plan?.items.filter { checkedItemIDs.contains($0.id) } ?? []
    }

    /// 当前勾选的字节数。
    package var checkedBytes: UInt64 {
        checkedItems.reduce(0) { $0 + $1.bytes }
    }

    /// 加载应用列表；首次加载时默认选中第一项并扫描，避免右栏空白。
    package func loadInstalledApps(selectFirst: Bool = true) async {
        guard appsPhase != .loading else { return }
        appsPhase = .loading
        do {
            let home = try await home()
            installedApps = try await engine.listInstalledApps(home: home)
            appsPhase = .loaded
            if let selectedApp,
                !installedApps.contains(where: { $0.id == selectedApp.id })
            {
                self.selectedApp = nil
                scanPhase = .idle
                checkedItemIDs = []
            }
            if selectFirst, selectedApp == nil, let first = visibleApps.first {
                await select(first)
            }
        } catch {
            appsPhase = .failed(error.localizedDescription)
        }
    }

    /// 重新加载应用列表（卸载/回滚完成后调用）；保留用户当前选择，不自动重新扫描。
    package func reloadInstalledApps() async {
        appsPhase = .idle
        await loadInstalledApps(selectFirst: false)
    }

    /// 从详情页跳到「软件更新」并定位该条更新。
    package func openSoftwareUpdate(for itemID: String) {
        softwareUpdates.focus(itemID: itemID)
        mode = .updates
    }

    /// 选择应用并立即只读扫描。
    package func select(_ app: InstalledApp) async {
        guard !isBusy else { return }
        selectedApp = app
        await scanSelectedApp()
    }

    /// 扫描当前选中的应用。
    package func scanSelectedApp() async {
        guard let selectedApp, !isBusy else { return }
        await scan(appPath: selectedApp.path)
    }

    /// 拖入 `.app` 后扫描；非 `.app` 给出温和提示。
    package func scanDroppedApp(url: URL) async {
        guard url.pathExtension.lowercased() == "app" else {
            dropError = "这里只接受 .app 应用包。请把应用本体拖进来，或从左侧列表选择。"
            return
        }
        dropError = nil
        mode = .installedApps
        await scan(appPath: url.path)
    }

    /// 清掉拖拽错误提示。
    package func clearDropError() {
        dropError = nil
    }

    /// 切换单条勾选。
    package func toggleItem(_ id: String) {
        if checkedItemIDs.contains(id) {
            checkedItemIDs.remove(id)
        } else {
            checkedItemIDs.insert(id)
        }
    }

    /// 类别内全选或取消。
    package func setCategory(_ category: UninstallCategory, checked: Bool) {
        guard let plan else { return }
        let ids = plan.items.filter { $0.category == category }.map(\.id)
        if checked {
            checkedItemIDs.formUnion(ids)
        } else {
            checkedItemIDs.subtract(ids)
        }
    }

    /// 当前意图实际要执行的条目。
    package func items(for intent: UninstallIntent) -> [UninstallItem] {
        if intent == .orphanCleanup {
            return orphans.checkedItems
        }
        guard let plan else { return [] }
        switch intent {
        case .fullUninstall:
            return checkedItems
        case .resetDataOnly:
            let checked = checkedItems.filter { $0.category != .appBundle }
            if !checked.isEmpty { return checked }
            return plan.items.filter {
                $0.category != .appBundle && $0.defaultChecked
            }
        case .orphanCleanup:
            return orphans.checkedItems
        }
    }

    /// 当前意图的字节合计。
    package func bytes(for intent: UninstallIntent) -> UInt64 {
        items(for: intent).reduce(0) { $0 + $1.bytes }
    }

    /// 执行卸载；包含普通文件、提权批次、偏好刷新与提示音。
    package func executeUninstall(intent: UninstallIntent, forceQuitProcesses: Bool) async {
        guard intent != .orphanCleanup, let plan, !isBusy else { return }
        let selected = items(for: intent)
        guard !selected.isEmpty else {
            executePhase = .failed("当前没有可执行的条目，请先勾选关联文件。")
            return
        }
        await runApplyPipeline(
            intent: intent,
            scopeLabel: plan.app.name,
            selected: selected,
            runningProcesses: plan.runningProcesses,
            forceQuitProcesses: forceQuitProcesses,
            pkgReceiptIDs: pkgReceiptIDs(for: selected, plan: plan),
            rescanOrphans: false
        )
    }

    /// 清理当前组勾选的孤立残留；与单应用卸载共用两段式执行与撤销闭环。
    package func executeOrphanCleanup() async {
        guard !isBusy else { return }
        let selected = orphans.checkedItems
        guard !selected.isEmpty else {
            executePhase = .failed("当前没有勾选的孤立残留，请先核对后勾选。")
            return
        }
        await runApplyPipeline(
            intent: .orphanCleanup,
            scopeLabel: "孤立残留",
            selected: selected,
            runningProcesses: [],
            forceQuitProcesses: false,
            pkgReceiptIDs: [],
            rescanOrphans: true
        )
    }

    private func runApplyPipeline(
        intent: UninstallIntent,
        scopeLabel: String,
        selected: [UninstallItem],
        runningProcesses: [RunningAppProcess],
        forceQuitProcesses: Bool,
        pkgReceiptIDs: [String],
        rescanOrphans: Bool
    ) async {
        executePhase = .executing(intent)
        lastExecutedIntent = intent
        do {
            let home = try await home()
            if !runningProcesses.isEmpty {
                await system.terminateProcesses(
                    runningProcesses,
                    forceAfterTimeout: forceQuitProcesses
                )
            }
            let agents = selected.filter { $0.category == .launchAgent }.map(\.path)
            if !agents.isEmpty {
                system.bootoutUserLaunchAgents(agents)
            }
            let request = UninstallApplyRequest(
                home: home,
                scopeLabel: scopeLabel,
                items: selected.map(executeItem),
                pkgReceiptIDs: pkgReceiptIDs
            )
            var report = try await engine.applyUninstall(request)
            if !report.pendingPrivileged.isEmpty {
                let privileged = await system.executePrivileged(
                    actions: report.pendingPrivileged,
                    home: home
                )
                report = try await engine.recordUninstallPrivileged(
                    RecordPrivilegedRequest(
                        home: home,
                        batchID: report.batchID,
                        outcomes: privileged.outcomes
                    )
                )
            }
            if !report.preferenceDomains.isEmpty {
                system.refreshPreferences(report.preferenceDomains)
            }
            lastUninstallBatch = report.trashedCount > 0 ? report : nil
            lastResultReport = report
            executePhase = .completed(report)
            CompletionChime.playIfEnabled()
            await onCompleted?()
            if rescanOrphans {
                await orphans.scan()
            }
        } catch {
            executePhase = .failed(error.localizedDescription)
        }
    }

    /// 撤销最近一次卸载，并回写系统域提权放回结果。
    package func rollbackLastUninstall() async {
        guard let batch = lastUninstallBatch, !isBusy else { return }
        executePhase = .rollingBack
        do {
            let home = try await home()
            var report = try await engine.rollbackUninstall(home: home, batchID: batch.batchID)
            if !report.pendingPrivilegedRestore.isEmpty {
                let restored = await system.executePrivilegedRestore(
                    actions: report.pendingPrivilegedRestore,
                    home: home
                )
                report = try await engine.recordUninstallPrivilegedRollback(
                    RecordPrivilegedRollbackRequest(
                        home: home,
                        batchID: batch.batchID,
                        outcomes: restored.outcomes
                    )
                )
            }
            lastRollbackReport = report
            lastUninstallBatch = nil
            executePhase = .rolledBack(report)
            await onCompleted?()
            if lastExecutedIntent == .orphanCleanup {
                await orphans.scan()
            }
        } catch {
            executePhase = .failed(error.localizedDescription)
        }
    }

    /// 收起执行/回滚结果，回到应用列表。
    package func dismissExecutionResult() {
        guard !isBusy else { return }
        executePhase = .idle
        lastRollbackReport = nil
    }

    private func scan(appPath: String) async {
        scanPhase = .scanning
        checkedItemIDs = []
        do {
            let home = try await home()
            let report = try await engine.scanAppUninstall(appPath: appPath, home: home)
            selectedApp = report.app
            scanPhase = .done(report)
            checkedItemIDs = Set(report.items.filter(\.defaultChecked).map(\.id))
        } catch {
            scanPhase = .failed(error.localizedDescription)
        }
    }

    private func executeItem(_ item: UninstallItem) -> UninstallExecuteItem {
        UninstallExecuteItem(
            itemID: item.id,
            path: item.path,
            category: item.category,
            bytes: item.bytes,
            requiresAdmin: item.requiresAdmin,
            confidence: item.confidence
        )
    }

    private func pkgReceiptIDs(for selected: [UninstallItem], plan: UninstallPlanReport) -> [String] {
        guard selected.contains(where: { $0.category == .pkgReceipts }) else { return [] }
        return plan.pkgReceiptIDs
    }
}
