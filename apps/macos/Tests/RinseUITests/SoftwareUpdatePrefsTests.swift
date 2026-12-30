import Foundation
import RinseContract
import Testing

@testable import RinseUI

/// 偏好读写、跳过版本闭环与跨页联动的落地行为。
@MainActor
@Suite struct SoftwareUpdatePrefsTests {
    private func temporaryPrefsURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
            .appendingPathComponent("software-update-prefs.json")
    }

    private func zulu() -> InstalledApp {
        UninstallFixtures.app(for: "Zulu", source: .homebrewCask(caskName: "zulu"))
    }

    private func makeModel(
        _ brew: StubHomebrewUpdateService,
        prefsURL: URL?
    ) -> SoftwareUpdateModel {
        SoftwareUpdateModel(
            homebrew: brew,
            prefsURL: prefsURL,
            isRunning: { _ in false },
            terminate: { _ in }
        )
    }

    @Test func prefsRoundTripAndCorruptFileFallsBackToDefaults() throws {
        let url = temporaryPrefsURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

        let prefs = SoftwareUpdatePrefs(
            skippedVersions: ["com.example.Zulu": "2.0"]
        )
        prefs.save(to: url)
        #expect(SoftwareUpdatePrefs.load(from: url) == prefs)

        try Data("{ 这不是 JSON".utf8).write(to: url)
        #expect(SoftwareUpdatePrefs.load(from: url) == SoftwareUpdatePrefs())
    }

    @Test func missingPrefsFileLoadsDefaults() {
        let url = temporaryPrefsURL()
        #expect(SoftwareUpdatePrefs.load(from: url) == SoftwareUpdatePrefs())
    }

    @Test func skippedVersionsPersistAcrossInstances() async {
        let url = temporaryPrefsURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

        let brew = StubHomebrewUpdateService()
        brew.setOutdated([HomebrewOutdatedCask(token: "zulu", currentVersion: "2.0")])
        let first = makeModel(brew, prefsURL: url)
        await first.checkForUpdates(apps: [zulu()])
        first.skipVersion(for: first.items[0].id)
        #expect(first.skippedVersions == ["com.example.Zulu": "2.0"])

        let second = makeModel(brew, prefsURL: url)
        #expect(second.skippedVersions == ["com.example.Zulu": "2.0"])
        await second.checkForUpdates(apps: [zulu()])
        #expect(second.visibleItems.isEmpty)
    }

    @Test func skippedVersionLeavesVisibleQueueAndReturnsThroughSkippedGroup() async {
        let brew = StubHomebrewUpdateService()
        brew.setOutdated([HomebrewOutdatedCask(token: "zulu", currentVersion: "2.0")])
        let model = makeModel(brew, prefsURL: nil)
        await model.checkForUpdates(apps: [zulu()])
        let bundleID = zulu().bundleID
        #expect(model.upgradeableCount == 1)

        model.skipVersion(for: model.items[0].id)

        #expect(model.visibleItems.isEmpty)
        #expect(model.skippedItems.map(\.app.bundleID) == [bundleID])
        #expect(model.upgradeableCount == 0)
        #expect(model.availableUpdate(for: bundleID) == nil)

        await model.upgradeAllHomebrew()
        #expect(brew.upgradeCalls.isEmpty)
    }

    @Test func newerUpstreamVersionRemindsAgainAndUnskipRestores() async {
        let brew = StubHomebrewUpdateService()
        brew.setOutdated([HomebrewOutdatedCask(token: "zulu", currentVersion: "2.0")])
        let model = makeModel(brew, prefsURL: nil)
        await model.checkForUpdates(apps: [zulu()])
        model.skipVersion(for: model.items[0].id)
        #expect(model.visibleItems.isEmpty)

        brew.setOutdated([HomebrewOutdatedCask(token: "zulu", currentVersion: "3.0")])
        await model.checkForUpdates(apps: [zulu()])
        #expect(model.visibleItems.map(\.targetVersion) == ["3.0"])
        #expect(model.availableUpdate(for: zulu().bundleID)?.targetVersion == "3.0")

        model.skipVersion(for: model.items[0].id)
        #expect(model.visibleItems.isEmpty)
        model.unskip(bundleID: zulu().bundleID)
        #expect(model.skippedItems.isEmpty)
        #expect(model.visibleItems.map(\.targetVersion) == ["3.0"])
    }

    @Test func openSoftwareUpdateSwitchesModeAndSetsFocus() async {
        let brew = StubHomebrewUpdateService()
        brew.setOutdated([HomebrewOutdatedCask(token: "zulu", currentVersion: "2.0")])
        let updates = makeModel(brew, prefsURL: nil)
        await updates.checkForUpdates(apps: [zulu()])
        let model = UninstallModel(
            engine: FakeEngine(),
            system: FakeUninstallSystemService(),
            home: { "/tmp" },
            softwareUpdates: updates
        )

        model.openSoftwareUpdate(for: updates.items[0].id)

        #expect(model.mode == .updates)
        #expect(updates.focusedItemID == updates.items[0].id)
        updates.clearFocus()
        #expect(updates.focusedItemID == nil)
    }
}
