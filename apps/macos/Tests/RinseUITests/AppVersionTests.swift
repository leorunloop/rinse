import Foundation
import Testing

@testable import RinseUI

struct AppVersionTests {
    @Test func displayVersionReadsShortVersion() {
        let info: [String: Any] = ["CFBundleShortVersionString": "0.1.13"]
        #expect(AppVersion.displayVersion(from: info) == "0.1.13")
    }

    @Test func displayVersionFallsBackToDevWhenMissingOrBlank() {
        #expect(AppVersion.displayVersion(from: nil) == "dev")
        #expect(AppVersion.displayVersion(from: [:]) == "dev")
        #expect(AppVersion.displayVersion(from: ["CFBundleShortVersionString": "   "]) == "dev")
    }

    @Test func settingsLabelOmitsDuplicateBuildNumber() {
        let same: [String: Any] = [
            "CFBundleShortVersionString": "0.1.13",
            "CFBundleVersion": "0.1.13",
        ]
        #expect(AppVersion.settingsLabel(from: same) == "0.1.13")

        let distinct: [String: Any] = [
            "CFBundleShortVersionString": "0.1.13",
            "CFBundleVersion": "42",
        ]
        #expect(AppVersion.settingsLabel(from: distinct) == "0.1.13 (42)")
        #expect(AppVersion.settingsLabel(from: nil) == "开发版")
    }

    @Test func releasesURLPointsToGitHubReleases() {
        #expect(AppVersion.releasesURL?.absoluteString == "https://github.com/leorunloop/rinse/releases")
    }
}
