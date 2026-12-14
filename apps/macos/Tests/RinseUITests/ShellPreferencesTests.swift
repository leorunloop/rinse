import Foundation
import Testing

@testable import RinseUI

/// 外壳偏好：默认开启、防幽灵进程不变量与 UserDefaults 持久化。
@MainActor
@Suite struct ShellPreferencesTests {
    private func isolatedDefaults() -> UserDefaults {
        let suite = "RinseUITests.ShellPreferences.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else {
            fatalError("无法创建隔离的 UserDefaults suite")
        }
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    @Test func defaultsEnableMenuBarResidencyButNotInitialGuideDismissal() {
        let preferences = ShellPreferences(defaults: isolatedDefaults())

        #expect(preferences.showMenuBarIcon)
        #expect(preferences.keepRunningInMenuBar)
        #expect(!preferences.hasDismissedFDAGuide)
        #expect(preferences.effectiveKeepRunningInMenuBar)
    }

    @Test func hidingMenuBarIconNeverLeavesAGhostProcess() {
        let preferences = ShellPreferences(defaults: isolatedDefaults())

        preferences.showMenuBarIcon = false
        #expect(preferences.keepRunningInMenuBar, "底层偏好保留，但实际驻留必须被强制关闭")
        #expect(!preferences.effectiveKeepRunningInMenuBar)

        preferences.showMenuBarIcon = true
        #expect(preferences.effectiveKeepRunningInMenuBar)

        preferences.keepRunningInMenuBar = false
        #expect(!preferences.effectiveKeepRunningInMenuBar)
    }

    @Test func allPreferencesPersistAcrossInstances() {
        let defaults = isolatedDefaults()
        let preferences = ShellPreferences(defaults: defaults)
        preferences.showMenuBarIcon = true
        preferences.keepRunningInMenuBar = false
        preferences.hasDismissedFDAGuide = true

        let reloaded = ShellPreferences(defaults: defaults)
        #expect(reloaded.showMenuBarIcon)
        #expect(!reloaded.keepRunningInMenuBar)
        #expect(reloaded.hasDismissedFDAGuide)
        #expect(!reloaded.effectiveKeepRunningInMenuBar)

        reloaded.showMenuBarIcon = false
        reloaded.keepRunningInMenuBar = true
        let hiddenReload = ShellPreferences(defaults: defaults)
        #expect(!hiddenReload.showMenuBarIcon)
        #expect(!hiddenReload.effectiveKeepRunningInMenuBar)
    }
}
