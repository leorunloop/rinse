import Foundation
import Testing

@testable import RinseContract
@testable import RinseUI

@MainActor
private final class SpyFDAGuideOpener: FDAGuideSystemOpening {
    var openSettingsCount = 0
    var revealCount = 0

    func openFullDiskAccessSettings() {
        openSettingsCount += 1
    }

    func revealRinseInFinder() {
        revealCount += 1
    }
}

/// FDA 引导：首次温和弹出、冒烟跳过、忽略持久化与已授权静默。
@MainActor
@Suite struct AppModelFDAGuideTests {
    private func isolatedPreferences() -> ShellPreferences {
        let suite = "RinseUITests.AppModelFDAGuide.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else {
            fatalError("无法创建隔离的 UserDefaults suite")
        }
        defaults.removePersistentDomain(forName: suite)
        return ShellPreferences(defaults: defaults)
    }

    private func model(
        preferences: ShellPreferences,
        access: FullDiskAccess,
        opener: SpyFDAGuideOpener = SpyFDAGuideOpener()
    ) -> AppModel {
        let engine = FakeEngine()
        engine.setStatusResult(.success(.fixture(fullDiskAccess: access)))
        return AppModel(
            engine: engine,
            shellPreferences: preferences,
            fdaGuideSystem: opener
        )
    }

    @Test func deniedAccessPresentsAutomaticallyOnlyOncePerSession() async {
        let model = model(preferences: isolatedPreferences(), access: .denied)
        await model.refreshStatus()

        model.maybePresentInitialFDAGuide(isAutoscanRequested: false)
        #expect(model.isShowingFDAGuide)

        model.dismissFDAGuide(remember: false)
        #expect(!model.isShowingFDAGuide)
        model.maybePresentInitialFDAGuide(isAutoscanRequested: false)
        #expect(!model.isShowingFDAGuide, "同一会话临时关闭后不应再次自动弹出")
    }

    @Test func autoscanRequestSkipsInitialGuide() async {
        let model = model(preferences: isolatedPreferences(), access: .denied)
        await model.refreshStatus()

        model.maybePresentInitialFDAGuide(isAutoscanRequested: true)

        #expect(!model.isShowingFDAGuide)
    }

    @Test func dismissedGuideStaysSilentForLaterSessions() async {
        let preferences = isolatedPreferences()
        let first = model(preferences: preferences, access: .denied)
        await first.refreshStatus()
        first.maybePresentInitialFDAGuide(isAutoscanRequested: false)
        #expect(first.isShowingFDAGuide)

        first.dismissFDAGuide(remember: true)
        #expect(preferences.hasDismissedFDAGuide)

        let second = model(preferences: preferences, access: .denied)
        await second.refreshStatus()
        second.maybePresentInitialFDAGuide(isAutoscanRequested: false)
        #expect(!second.isShowingFDAGuide)
    }

    @Test func grantedAccessNeverPresentsTheGuide() async {
        let model = model(preferences: isolatedPreferences(), access: .granted)
        await model.refreshStatus()

        model.maybePresentInitialFDAGuide(isAutoscanRequested: false)

        #expect(model.fullDiskAccess == .granted)
        #expect(!model.isShowingFDAGuide)
    }

    @Test func guideSystemActionsStayInjectable() {
        let opener = SpyFDAGuideOpener()
        let model = model(preferences: isolatedPreferences(), access: .denied, opener: opener)

        model.openFullDiskAccessSettings()
        model.revealRinseInFinder()

        #expect(opener.openSettingsCount == 1)
        #expect(opener.revealCount == 1)
    }

    @Test func openMemoryDrainFromSpaceReturnsToOverview() {
        let model = model(preferences: isolatedPreferences(), access: .granted)

        model.openSpace()
        #expect(model.route == .space)

        model.openMemoryDrain()

        #expect(model.route == .overview)
        #expect(model.isShowingMemoryDrain)
    }

    @Test func coldLaunchInitializationRunsOnlyOnce() async {
        let engine = FakeEngine()
        engine.setStatusResult(.success(.fixture(fullDiskAccess: .granted)))
        let model = AppModel(engine: engine, shellPreferences: isolatedPreferences())

        await model.performInitialLaunchIfNeeded(isAutoscanRequested: true)
        await model.performInitialLaunchIfNeeded(isAutoscanRequested: true)

        #expect(engine.loadConfigHomes.count == 1)
        #expect(engine.scanRequests.count == 1)
    }
}
