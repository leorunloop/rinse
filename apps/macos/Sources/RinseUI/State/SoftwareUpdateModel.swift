import AppKit
import Foundation
import Observation
import RinseContract

/// 需要用户先退出应用才能继续的单项升级。
package struct SoftwareUpdateExitRequest: Equatable, Identifiable, Sendable {
    /// 与更新条目 id 一一对应。
    package let id: String
    /// 提示中的应用名。
    package let appName: String
}

/// 第三方应用更新状态机：检查 Homebrew Cask，并按顺序逐项升级。
@MainActor
@Observable
package final class SoftwareUpdateModel {
    /// 最近一次检查或归类所处的阶段。
    package private(set) var checkPhase: SoftwareUpdateCheckPhase = .idle
    /// 最近一次成功完成检查的时间。
    package private(set) var lastCheckedAt: Date?
    /// 有更新版本的 Homebrew Cask；其他来源留待后续接入。
    package private(set) var items: [SoftwareUpdateItem] = []
    /// 检查确认已是最新版本的 Homebrew 应用。
    package private(set) var upToDateApps: [InstalledApp] = []
    /// 本次检查是否发现了 brew；缺失只影响 Homebrew 分组。
    package private(set) var isHomebrewAvailable = true
    /// 已识别的 App Store 应用；更新交由系统处理。
    package private(set) var appStoreApps: [InstalledApp] = []
    /// 未识别标准更新协议的直装应用。
    package private(set) var inAppManagedApps: [InstalledApp] = []
    /// 上游发布新版本号后自动重新提醒，因此键为 `bundleID`、值为被跳过的目标版本。
    package private(set) var skippedVersions: [String: String] = [:]
    /// 供跨页跳转定位的目标条目；消费后由界面清空。
    package var focusedItemID: String?
    /// 串行队列是否运行中（包含等待用户确认退出的单项）。
    package private(set) var isUpgrading = false
    /// 当前批量队列的总数与已完成数，供卡片头展示真实进度。
    package private(set) var queueTotalCount = 0
    package private(set) var queueCompletedCount = 0
    /// 正在升级项的真实阶段文案（来自 brew 流式输出；串行队列同时仅有一项更新中）。
    package private(set) var activeUpgradeStageLabel: String?
    /// 当前需要用户确认退出的目标。
    package private(set) var exitRequest: SoftwareUpdateExitRequest?

    /// 是否正在检查更新。
    package var isChecking: Bool { checkPhase == .checking }

    /// 可排队升级且尚未完成的 Homebrew Cask ID；不含已跳过版本。
    private var upgradeableHomebrewIDs: [String] {
        visibleItems.compactMap { item in
            guard item.source.isHomebrew else { return nil }
            switch item.actionState {
            case .idle, .failed, .queued: return item.id
            case .updating, .updated: return nil
            }
        }
    }

    /// 可排队升级且尚未完成的 Homebrew Cask 数；不含已跳过版本。
    package var upgradeableCount: Int { upgradeableHomebrewIDs.count }

    /// 未被跳过当前目标版本的条目，供页面与跨页联动使用。
    package var visibleItems: [SoftwareUpdateItem] {
        items.filter { !isSkipped($0) }
    }

    /// 被跳过当前目标版本的条目，用于「已跳过」分组与恢复提醒。
    package var skippedItems: [SoftwareUpdateItem] {
        items.filter { isSkipped($0) }
    }

    @ObservationIgnored private let homebrew: any HomebrewUpdating
    @ObservationIgnored private let sparkle: any SparkleUpdating
    @ObservationIgnored private let isRunningApp: @MainActor @Sendable (InstalledApp) -> Bool
    @ObservationIgnored private let terminateApp: @MainActor @Sendable (InstalledApp) async -> Void
    @ObservationIgnored private let prefsURL: URL?
    /// 有应用升级完成后刷新宿主状态。
    @ObservationIgnored package var onUpgraded: (@MainActor () async -> Void)?

    /// 创建未检查的状态机；测试可注入 brew 与运行中应用行为。
    package init(
        homebrew: any HomebrewUpdating = SystemHomebrewUpdateService(),
        sparkle: any SparkleUpdating = SystemSparkleUpdateService(),
        prefsURL: URL? = SoftwareUpdatePrefs.defaultURL,
        isRunning: (@MainActor @Sendable (InstalledApp) -> Bool)? = nil,
        terminate: (@MainActor @Sendable (InstalledApp) async -> Void)? = nil
    ) {
        self.homebrew = homebrew
        self.sparkle = sparkle
        self.prefsURL = prefsURL
        let loaded = prefsURL.map { SoftwareUpdatePrefs.load(from: $0) } ?? SoftwareUpdatePrefs()
        skippedVersions = loaded.skippedVersions
        isRunningApp = isRunning ?? Self.defaultIsRunning
        terminateApp = terminate ?? Self.defaultTerminate
    }

    /// 跳过某个条目的当前目标版本；若该项正在排队一并退队。
    package func skipVersion(for itemID: String) {
        guard let index = items.firstIndex(where: { $0.id == itemID }) else { return }
        if items[index].actionState == .queued {
            items[index].actionState = .idle
        }
        skippedVersions[items[index].app.bundleID] = items[index].targetVersion
        persistPrefs()
    }

    /// 恢复某个应用的提醒；移除该 bundleID 的跳过记录。
    package func unskip(bundleID: String) {
        guard skippedVersions.removeValue(forKey: bundleID) != nil else { return }
        persistPrefs()
    }

    /// 当前可见且有可用更新的条目；已升级完成的不再返回。
    package func availableUpdate(for bundleID: String) -> SoftwareUpdateItem? {
        visibleItems.first { $0.app.bundleID == bundleID && $0.actionState != .updated }
    }

    /// 从其他页面跳转时设置聚焦目标；选中到具体条目后由消费方清空。
    package func focus(itemID: String) {
        focusedItemID = items.contains { $0.id == itemID } ? itemID : nil
    }

    /// 消费一次聚焦请求，避免切换标签后再次滚动。
    package func clearFocus() {
        focusedItemID = nil
    }

    private func isSkipped(_ item: SoftwareUpdateItem) -> Bool {
        skippedVersions[item.app.bundleID] == item.targetVersion
    }

    private func persistPrefs() {
        guard let prefsURL else { return }
        SoftwareUpdatePrefs(skippedVersions: skippedVersions).save(to: prefsURL)
    }

    /// 并发查询 Homebrew Cask 与 Sparkle Appcast，再统一归类。
    package func checkForUpdates(apps: [InstalledApp]) async {
        guard !isChecking, !isUpgrading else { return }
        let previousPhase = checkPhase
        checkPhase = .checking
        let available = homebrew.locateBrew() != nil
        let hasCaskApps = apps.contains { if case .homebrewCask = $0.source { true } else { false } }
        let sparkleTask = Task { await sparkle.checkUpdates(for: apps) }
        var outdated: [HomebrewOutdatedCask] = []
        if available, hasCaskApps {
            do {
                outdated = try await homebrew.outdatedCasks()
            } catch {
                sparkleTask.cancel()
                checkPhase = .failed(error.localizedDescription)
                return
            }
        }
        let sparkleResults = await sparkleTask.value
        guard !Task.isCancelled else {
            checkPhase = previousPhase
            return
        }
        applyCheck(
            apps: apps,
            outdated: outdated,
            homebrewAvailable: available,
            sparkle: sparkleResults
        )
        lastCheckedAt = Date()
        checkPhase = .done
    }

    /// 升级单个 Homebrew Cask。
    package func upgrade(itemID: String) async {
        guard !isUpgrading else { return }
        guard let item = visibleItems.first(where: { $0.id == itemID }), item.source.isHomebrew else { return }
        await runUpgradeQueue([itemID])
    }

    /// 将尚未完成的 Homebrew 项加入一次串行队列。
    package func upgradeAllHomebrew() async {
        guard !isUpgrading else { return }
        let queue = upgradeableHomebrewIDs
        guard !queue.isEmpty else { return }
        await runUpgradeQueue(queue)
    }

    /// 只取消尚未开始的排队项；正在运行及已结束项保留状态。
    package func cancelPendingUpdates() {
        for index in items.indices where items[index].actionState == .queued {
            items[index].actionState = .idle
        }
    }

    /// 用户确认退出当前项后，温和退出应用并继续队列。
    package func confirmExitAndUpgrade() async {
        guard let request = exitRequest, let entry = items.first(where: { $0.id == request.id }) else { return }
        exitRequest = nil
        await terminateApp(entry.app)
        if isRunningApp(entry.app) {
            setState(.failed(message: "应用仍在运行，请手动退出后再更新。"), for: entry.id)
        } else {
            await performUpgrade(entry)
        }
        queueCompletedCount += 1
        await drainQueue()
    }

    /// 取消当前项并继续剩余排队项。
    package func cancelExitAndUpgrade() {
        guard let request = exitRequest else { return }
        exitRequest = nil
        setState(.idle, for: request.id)
        Task { await drainQueue() }
    }

    private func applyCheck(
        apps: [InstalledApp],
        outdated: [HomebrewOutdatedCask],
        homebrewAvailable: Bool,
        sparkle: [String: SparkleCheckOutcome]
    ) {
        let targets = Dictionary(
            outdated.map { ($0.token.lowercased(), $0.currentVersion) },
            uniquingKeysWith: { new, _ in new }
        )
        let byName: (InstalledApp, InstalledApp) -> Bool = {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        var homebrewItems: [SoftwareUpdateItem] = []
        var sparkleItems: [SoftwareUpdateItem] = []
        var latest: [InstalledApp] = []
        var storeApps: [InstalledApp] = []
        var directApps: [InstalledApp] = []

        for app in apps {
            switch app.source {
            case .homebrewCask(let cask):
                guard homebrewAvailable else { continue }
                if let target = targets[cask.lowercased()], target != app.version {
                    homebrewItems.append(
                        SoftwareUpdateItem(
                            app: app,
                            targetVersion: target,
                            releaseNotesSummary: nil,
                            releaseNotesURL: nil,
                            downloadURL: nil,
                            source: .homebrewCask(cask)
                        )
                    )
                } else {
                    latest.append(app)
                }
            case .appStore:
                storeApps.append(app)
            case .direct:
                switch sparkle[app.id] {
                case .updateAvailable(let info):
                    sparkleItems.append(
                        SoftwareUpdateItem(
                            app: app,
                            targetVersion: info.targetVersion,
                            releaseNotesSummary: info.releaseNotesSummary,
                            releaseNotesURL: info.releaseNotesURL,
                            downloadURL: info.downloadURL,
                            source: .sparkle
                        )
                    )
                case .upToDate:
                    latest.append(app)
                case .notSparkle, .failed, .none:
                    directApps.append(app)
                }
            case .unknown:
                directApps.append(app)
            }
        }

        items =
            homebrewItems.sorted { byName($0.app, $1.app) }
            + sparkleItems.sorted { byName($0.app, $1.app) }
        upToDateApps = latest.sorted(by: byName)
        appStoreApps = storeApps.sorted(by: byName)
        inAppManagedApps = directApps.sorted(by: byName)
        isHomebrewAvailable = homebrewAvailable
    }

    private func setState(_ state: SoftwareUpdateActionState, for id: String) {
        if let index = items.firstIndex(where: { $0.id == id }) {
            items[index].actionState = state
        }
    }

    private func runUpgradeQueue(_ queue: [String]) async {
        isUpgrading = true
        queueTotalCount = queue.count
        queueCompletedCount = 0
        for id in queue {
            setState(.queued, for: id)
        }
        await drainQueue()
    }

    private func drainQueue() async {
        while let index = items.firstIndex(where: { $0.actionState == .queued }) {
            let item = items[index]
            setState(.updating, for: item.id)
            if isRunningApp(item.app) {
                exitRequest = SoftwareUpdateExitRequest(id: item.id, appName: item.app.name)
                return
            }
            await performUpgrade(item)
            queueCompletedCount += 1
        }
        isUpgrading = false
        queueTotalCount = 0
        queueCompletedCount = 0
        activeUpgradeStageLabel = nil
        exitRequest = nil
    }

    private static func defaultIsRunning(_ app: InstalledApp) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).isEmpty
    }

    private static func defaultTerminate(_ app: InstalledApp) async {
        for running in NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID) {
            running.terminate()
        }
        for _ in 0..<50 {
            if NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).isEmpty {
                return
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    private func performUpgrade(_ item: SoftwareUpdateItem) async {
        guard case .homebrewCask(let caskName) = item.source else { return }
        let itemID = item.id
        activeUpgradeStageLabel = HomebrewUpgradeStage.downloading.label
        defer { activeUpgradeStageLabel = nil }
        do {
            try await homebrew.upgradeCask(caskName) { [weak self] stage in
                Task { @MainActor in
                    guard let self,
                        self.items.contains(where: { $0.id == itemID && $0.actionState == .updating })
                    else { return }
                    self.activeUpgradeStageLabel = stage.label
                }
            }
            setState(.updated, for: itemID)
            await onUpgraded?()
        } catch {
            let command: String?
            if case HomebrewUpdateError.requiresAdminPassword(let manual) = error {
                command = manual
            } else {
                command = nil
            }
            setState(.failed(message: error.localizedDescription, manualCommand: command), for: itemID)
        }
    }
}
