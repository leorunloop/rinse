import Foundation
import RinseContract
import Testing
import os

@testable import RinseUI

final class StubHomebrewUpdateService: HomebrewUpdating, @unchecked Sendable {
    enum Event: Equatable, Sendable {
        case outdated
        case upgrade(String)
    }

    private struct State: Sendable {
        var brewPath: String? = "/opt/homebrew/bin/brew"
        var outdated: [HomebrewOutdatedCask] = []
        var outdatedError: HomebrewUpdateError?
        var upgradeError: HomebrewUpdateError?
        var events: [Event] = []
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    let gate = Gate()

    init(brewPath: String? = "/opt/homebrew/bin/brew") {
        state.withLock { $0.brewPath = brewPath }
    }

    func locateBrew() -> String? { state.withLock { $0.brewPath } }

    func outdatedCasks() async throws -> [HomebrewOutdatedCask] {
        state.withLock { $0.events.append(.outdated) }
        if let error = state.withLock({ $0.outdatedError }) { throw error }
        return state.withLock { $0.outdated }
    }

    func upgradeCask(
        _ caskName: String,
        onStage: @escaping @Sendable (HomebrewUpgradeStage) -> Void
    ) async throws {
        state.withLock { $0.events.append(.upgrade(caskName)) }
        if await gate.isBlocked(caskName) {
            await gate.wait(caskName)
        }
        if let error = state.withLock({ $0.upgradeError }) {
            throw error
        }
    }

    func setOutdated(_ casks: [HomebrewOutdatedCask]) {
        state.withLock {
            $0.outdated = casks
            $0.outdatedError = nil
        }
    }

    func setOutdatedError(_ error: HomebrewUpdateError?) {
        state.withLock { $0.outdatedError = error }
    }

    func setUpgradeError(_ error: HomebrewUpdateError?) {
        state.withLock { $0.upgradeError = error }
    }

    var events: [Event] { state.withLock { $0.events } }
    var upgradeCalls: [String] { events.compactMap { if case .upgrade(let name) = $0 { name } else { nil } } }
}

actor Gate {
    private var blocked = Set<String>()

    func block(_ name: String) { blocked.insert(name) }
    func isBlocked(_ name: String) -> Bool { blocked.contains(name) }
    func wait(_ name: String) async {
        while blocked.contains(name) {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }
    func release(_ name: String) { blocked.remove(name) }
}

private final class StubSparkleUpdateService: SparkleUpdating, @unchecked Sendable {
    private let state = OSAllocatedUnfairLock(initialState: [String: SparkleCheckOutcome]())

    func checkUpdates(for apps: [InstalledApp]) async -> [String: SparkleCheckOutcome] {
        var results: [String: SparkleCheckOutcome] = [:]
        let configured = state.withLock { $0 }
        for app in apps where app.source == .direct {
            results[app.id] = configured[app.id] ?? .notSparkle
        }
        return results
    }

    func set(_ outcome: SparkleCheckOutcome, for appID: String) {
        state.withLock { $0[appID] = outcome }
    }
}

private final class RunningAppStub: @unchecked Sendable {
    private let state = OSAllocatedUnfairLock(initialState: Set<String>())
    func markRunning(_ bundleID: String) { state.withLock { _ = $0.insert(bundleID) } }
    func isRunning(_ bundleID: String) -> Bool { state.withLock { $0.contains(bundleID) } }
    func terminate(_ bundleID: String) { state.withLock { _ = $0.remove(bundleID) } }
}

private enum Fixture {
    static func app(_ name: String, _ source: AppSource) -> InstalledApp {
        UninstallFixtures.app(for: name, source: source)
    }

    static func outdated(_ name: String, _ version: String = "2.0") -> HomebrewOutdatedCask {
        HomebrewOutdatedCask(token: name, currentVersion: version)
    }
}

/// Homebrew Cask 检查、串行升级与运行中应用确认。
@MainActor
@Suite struct SoftwareUpdateModelTests {
    private func makeModel(
        _ brew: StubHomebrewUpdateService,
        running: RunningAppStub = RunningAppStub(),
        sparkle: StubSparkleUpdateService = StubSparkleUpdateService()
    ) -> SoftwareUpdateModel {
        SoftwareUpdateModel(
            homebrew: brew,
            sparkle: sparkle,
            prefsURL: nil,
            isRunning: { running.isRunning($0.bundleID) },
            terminate: { running.terminate($0.bundleID) }
        )
    }

    private func checkedTwoCasks(
        _ brew: StubHomebrewUpdateService,
        running: RunningAppStub = RunningAppStub()
    ) async -> SoftwareUpdateModel {
        let model = makeModel(brew, running: running)
        brew.setOutdated([Fixture.outdated("alpha"), Fixture.outdated("beta")])
        await model.checkForUpdates(apps: [
            Fixture.app("Alpha", .homebrewCask(caskName: "alpha")),
            Fixture.app("Beta", .homebrewCask(caskName: "beta")),
        ])
        return model
    }

    private func waitForUpgrade(_ brew: StubHomebrewUpdateService, _ cask: String) async {
        while !brew.upgradeCalls.contains(cask) {
            await Task.yield()
        }
    }

    @Test func startsIdleWithDefaultPrefs() {
        let model = UninstallModel(
            engine: FakeEngine(),
            system: FakeUninstallSystemService(),
            home: { "/tmp" },
            softwareUpdates: SoftwareUpdateModel(prefsURL: nil)
        )
        #expect(model.mode == .installedApps)
        #expect(model.softwareUpdates.checkPhase == .idle)
        #expect(model.softwareUpdates.items.isEmpty)
        #expect(!model.softwareUpdates.isUpgrading)
        #expect(model.softwareUpdates.onUpgraded != nil)
        #expect(SoftwareUpdatePrefs().skippedVersions.isEmpty)
    }

    @Test func decodesMultiVersionAndEmptyOutdatedJSON() throws {
        let json = """
            {"formulae":[],"casks":[
                {"name":"alpha","installed_versions":["1.0","1.1"],"current_version":"2.0"},
                {"name":"beta","installed_versions":[],"current_version":"3.0"}
            ]}
            """
        let casks = try SystemHomebrewUpdateService.decodeOutdated(json)
        #expect(casks.map(\.token) == ["alpha", "beta"])
        #expect(casks.first?.currentVersion == "2.0")
        #expect(casks.last?.currentVersion == "3.0")
        #expect(try SystemHomebrewUpdateService.decodeOutdated(#"{"casks":[]}"#).isEmpty)
        #expect(throws: HomebrewUpdateError.self) { try SystemHomebrewUpdateService.decodeOutdated("") }
        #expect(throws: HomebrewUpdateError.self) { try SystemHomebrewUpdateService.decodeOutdated("not JSON") }
    }

    @Test func checkSplitsNewerAndCurrentApps() async {
        let brew = StubHomebrewUpdateService()
        let model = makeModel(brew)
        let alpha = Fixture.app("Alpha", .homebrewCask(caskName: "Alpha"))
        let beta = Fixture.app("Beta", .homebrewCask(caskName: "beta"))
        let gamma = Fixture.app("Gamma", .homebrewCask(caskName: "gamma"))
        brew.setOutdated([Fixture.outdated("alpha", "2.0"), Fixture.outdated("gamma", "1.0")])
        let store = Fixture.app("Store", .appStore)
        let direct = Fixture.app("Direct", .direct)
        await model.checkForUpdates(apps: [beta, direct, alpha, store, gamma])

        #expect(model.checkPhase == .done)
        #expect(model.isHomebrewAvailable)
        #expect(model.items.map(\.id) == [alpha.id])
        #expect(model.items.first?.targetVersion == "2.0")
        #expect(model.items.first?.currentVersion == "1.0")
        #expect(model.items.first?.actionState == .idle)
        #expect(model.upToDateApps.map(\.id) == [beta.id, gamma.id])
        #expect(model.appStoreApps.map(\.id) == [store.id])
        #expect(model.inAppManagedApps.map(\.id) == [direct.id])
        #expect(model.upgradeableCount == 1)
        #expect(model.lastCheckedAt != nil)
        #expect(brew.events == [.outdated])
    }

    @Test func missingBrewStillClassifiesAppsWithoutRunningBrew() async {
        let brew = StubHomebrewUpdateService(brewPath: nil)
        let model = makeModel(brew)
        let cask = Fixture.app("Alpha", .homebrewCask(caskName: "alpha"))
        let store = Fixture.app("Store", .appStore)
        await model.checkForUpdates(apps: [cask, store])

        #expect(model.checkPhase == .done)
        #expect(!model.isHomebrewAvailable)
        #expect(model.items.isEmpty)
        #expect(model.upToDateApps.isEmpty)
        #expect(model.appStoreApps.map(\.id) == [store.id])
        #expect(brew.events.isEmpty)
        await model.upgradeAllHomebrew()
        #expect(brew.upgradeCalls.isEmpty)
    }

    @Test func failedOutdatedQueryDoesNotPublishStaleResults() async {
        let brew = StubHomebrewUpdateService()
        let model = makeModel(brew)
        let alpha = Fixture.app("Alpha", .homebrewCask(caskName: "alpha"))
        brew.setOutdated([Fixture.outdated("alpha")])
        await model.checkForUpdates(apps: [alpha])
        let checkedAt = model.lastCheckedAt
        brew.setOutdatedError(.failed("brew query broke"))
        await model.checkForUpdates(apps: [alpha])

        #expect(model.checkPhase == .failed("brew query broke"))
        #expect(model.lastCheckedAt == checkedAt)
        #expect(model.items.count == 1)
    }

    @Test func singleUpgradeRefreshesAndRetriesAfterFailure() async {
        let brew = StubHomebrewUpdateService()
        let model = makeModel(brew)
        brew.setOutdated([Fixture.outdated("alpha")])
        await model.checkForUpdates(apps: [Fixture.app("Alpha", .homebrewCask(caskName: "alpha"))])
        var refreshed = 0
        model.onUpgraded = { refreshed += 1 }

        brew.setUpgradeError(.failed("disk full"))
        await model.upgrade(itemID: model.items[0].id)
        #expect(model.items[0].actionState == .failed(message: "disk full", manualCommand: nil))
        #expect(refreshed == 0)

        brew.setUpgradeError(nil)
        await model.upgrade(itemID: model.items[0].id)
        #expect(model.items[0].actionState == .updated)
        #expect(model.upgradeableCount == 0)
        #expect(refreshed == 1)
        #expect(brew.upgradeCalls == ["alpha", "alpha"])
        #expect(!model.isUpgrading)
    }

    @Test func upgradeAllIsSerialAndCancelPendingKeepsActiveAndUpdated() async {
        let brew = StubHomebrewUpdateService()
        let model = await checkedTwoCasks(brew)
        await brew.gate.block("alpha")
        var refreshed = 0
        model.onUpgraded = { refreshed += 1 }

        let task = Task { await model.upgradeAllHomebrew() }
        await waitForUpgrade(brew, "alpha")
        #expect(model.items.map(\.actionState) == [.updating, .queued])
        #expect(model.isUpgrading)
        #expect(model.upgradeableCount == 1)

        model.cancelPendingUpdates()
        #expect(model.items.map(\.actionState) == [.updating, .idle])
        await brew.gate.release("alpha")
        await task.value
        #expect(brew.upgradeCalls == ["alpha"])
        #expect(model.items.map(\.actionState) == [.updated, .idle])
        #expect(refreshed == 1)
        #expect(!model.isUpgrading)

        brew.setUpgradeError(.requiresAdminPassword(command: "brew upgrade --cask beta"))
        await model.upgrade(itemID: model.items[1].id)
        #expect(
            model.items[1].actionState
                == .failed(
                    message: HomebrewUpdateError.requiresAdminPassword(command: "brew upgrade --cask beta")
                        .localizedDescription,
                    manualCommand: "brew upgrade --cask beta"
                )
        )
        #expect(refreshed == 1)

        brew.setUpgradeError(nil)
        await model.upgradeAllHomebrew()
        #expect(brew.upgradeCalls == ["alpha", "beta", "beta"])
        #expect(model.items.map(\.actionState) == [.updated, .updated])
        #expect(refreshed == 2)
    }

    @Test(.timeLimit(.minutes(1))) func runningAppWaitsForExitConfirmationAndRefreshesAfterUpgrade() async {
        let brew = StubHomebrewUpdateService()
        let running = RunningAppStub()
        let model = await checkedTwoCasks(brew, running: running)
        running.markRunning("com.example.Alpha")

        await model.upgradeAllHomebrew()
        #expect(model.exitRequest?.appName == "Alpha")
        #expect(model.items.map(\.actionState) == [.updating, .queued])
        #expect(brew.upgradeCalls.isEmpty)

        await model.confirmExitAndUpgrade()
        #expect(!running.isRunning("com.example.Alpha"))
        #expect(brew.upgradeCalls == ["alpha", "beta"])
        #expect(model.items.map(\.actionState) == [.updated, .updated])
        #expect(model.exitRequest == nil)
        #expect(!model.isUpgrading)
    }

    @Test(.timeLimit(.minutes(1))) func cancellingExitSkipsOnlyCurrentItem() async {
        let brew = StubHomebrewUpdateService()
        let running = RunningAppStub()
        let model = await checkedTwoCasks(brew, running: running)
        running.markRunning("com.example.Alpha")

        await model.upgradeAllHomebrew()
        #expect(model.exitRequest?.appName == "Alpha")
        model.cancelExitAndUpgrade()
        for _ in 0..<10 { await Task.yield() }
        #expect(brew.upgradeCalls == ["beta"])
        #expect(model.items.map(\.actionState) == [.idle, .updated])
        #expect(running.isRunning("com.example.Alpha"))
    }

    @Test func uninstallHostReloadsInstalledAppsAfterUpgrade() async {
        let brew = StubHomebrewUpdateService()
        let engine = FakeEngine()
        let alpha = Fixture.app("Alpha", .homebrewCask(caskName: "alpha"))
        engine.setListAppsResult(.success([alpha]))
        let updates = SoftwareUpdateModel(homebrew: brew, prefsURL: nil, isRunning: { _ in false })
        let model = UninstallModel(
            engine: engine,
            system: FakeUninstallSystemService(),
            home: { "/tmp" },
            softwareUpdates: updates
        )
        await model.loadInstalledApps(selectFirst: false)
        brew.setOutdated([Fixture.outdated("alpha")])
        await model.softwareUpdates.checkForUpdates(apps: model.installedApps)
        await model.softwareUpdates.upgrade(itemID: model.softwareUpdates.items[0].id)
        #expect(model.softwareUpdates.items[0].actionState == .updated)
        #expect(model.appsPhase == .loaded)
        #expect(engine.uninstallScanRequests.isEmpty)
    }

    @Test func mergesHomebrewAndSparkleUpdatesInOrderAndKeepsSparkleOutOfQueue() async {
        let brew = StubHomebrewUpdateService()
        let sparkle = StubSparkleUpdateService()
        let model = makeModel(brew, sparkle: sparkle)
        let zulu = Fixture.app("Zulu", .homebrewCask(caskName: "zulu"))
        let sparkly = Fixture.app("Sparkly", .direct)
        let fresh = Fixture.app("Fresh", .direct)
        let plain = Fixture.app("Plain", .direct)
        let broken = Fixture.app("Broken", .direct)
        brew.setOutdated([Fixture.outdated("zulu", "2.0")])
        sparkle.set(
            .updateAvailable(
                SparkleUpdateInfo(
                    targetVersion: "4.0",
                    releaseNotesSummary: "新特性",
                    releaseNotesURL: URL(string: "https://example.com/notes"),
                    downloadURL: URL(string: "https://example.com/app.dmg")
                )
            ),
            for: sparkly.id
        )
        sparkle.set(.upToDate, for: fresh.id)
        sparkle.set(.failed("feed broke"), for: broken.id)

        await model.checkForUpdates(apps: [zulu, sparkly, fresh, plain, broken])

        #expect(model.items.map(\.app.name) == ["Zulu", "Sparkly"])
        #expect(model.items.map(\.source) == [.homebrewCask("zulu"), .sparkle])
        #expect(model.items.last?.targetVersion == "4.0")
        #expect(model.items.last?.releaseNotesSummary == "新特性")
        #expect(model.items.last?.downloadURL == URL(string: "https://example.com/app.dmg"))
        #expect(model.upToDateApps.map(\.name) == ["Fresh"])
        #expect(model.inAppManagedApps.map(\.name) == ["Broken", "Plain"])
        #expect(model.upgradeableCount == 1)

        await model.upgradeAllHomebrew()
        #expect(brew.upgradeCalls == ["zulu"])
        #expect(model.items.last?.actionState == .idle)
    }

    @Test func sparkleStillWorksWhenBrewIsMissing() async {
        let brew = StubHomebrewUpdateService(brewPath: nil)
        let sparkle = StubSparkleUpdateService()
        let model = makeModel(brew, sparkle: sparkle)
        let cask = Fixture.app("Alpha", .homebrewCask(caskName: "alpha"))
        let sparkly = Fixture.app("Sparkly", .direct)
        sparkle.set(
            .updateAvailable(
                SparkleUpdateInfo(
                    targetVersion: "2.5",
                    releaseNotesSummary: nil,
                    releaseNotesURL: nil,
                    downloadURL: nil
                )), for: sparkly.id)

        await model.checkForUpdates(apps: [cask, sparkly])

        #expect(model.checkPhase == .done)
        #expect(!model.isHomebrewAvailable)
        #expect(model.items.map(\.app.name) == ["Sparkly"])
        #expect(model.items.first?.source == .sparkle)
        #expect(brew.events.isEmpty)
    }
}
