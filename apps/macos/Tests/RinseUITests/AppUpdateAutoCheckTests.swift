import Foundation
import Testing

@testable import RinseUI

@MainActor
@Suite(.serialized) struct AppUpdateAutoCheckTests {
    @Test func silentAutoCheckNotifiesOncePerVersionAndSwallowsErrors() async throws {
        let suiteName = "rinse.update.autocheck.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let release14 = makeSampleRelease(tag: "v0.1.14", digest: nil)
        let release15 = makeSampleRelease(tag: "v0.1.15", digest: nil)
        let checker = FakeUpdateChecker(results: [
            .failure(AppUpdateError.networkTimeout),
            .success(AppUpdateCheckResult(release: release14, usedCachedETag: false)),
            .success(AppUpdateCheckResult(release: release14, usedCachedETag: true)),
            .success(AppUpdateCheckResult(release: release15, usedCachedETag: false)),
        ])
        var clock = Date(timeIntervalSince1970: 1_000_000)

        let model = AppUpdateModel(
            checker: checker,
            downloader: FakeUpdateDownloader(),
            workspace: FakeWorkspaceOpener(),
            userDefaults: defaults,
            now: { clock },
            autoCheckIntervalSeconds: 3_600,
            currentVersionProvider: { "0.1.13" },
            architectureProvider: { "arm64" }
        )

        // 网络失败静默忽略，不进入 failed 且不写入节流时间。
        await model.checkForUpdatesSilentlyIfNeeded()
        #expect(model.state == .idle)
        #expect(model.pendingToastRelease == nil)
        #expect(model.availableUpdateVersion == nil)

        // 首次发现 v0.1.14：点亮顶栏圆点并弹一次轻提示。
        await model.checkForUpdatesSilentlyIfNeeded()
        #expect(model.availableUpdateVersion == "0.1.14")
        #expect(model.pendingToastRelease?.tagName == "v0.1.14")
        model.dismissUpdateToast()
        #expect(model.pendingToastRelease == nil)

        // 间隔到期后再次静默检查同一版本：保留圆点，但不再重复弹轻提示。
        clock = clock.addingTimeInterval(7_200)
        await model.checkForUpdatesSilentlyIfNeeded()
        #expect(model.availableUpdateVersion == "0.1.14")
        #expect(model.pendingToastRelease == nil)

        // 出现更新版本 v0.1.15：再次触发一次轻提示。
        clock = clock.addingTimeInterval(7_200)
        await model.checkForUpdatesSilentlyIfNeeded()
        #expect(model.availableUpdateVersion == "0.1.15")
        #expect(model.pendingToastRelease?.tagName == "v0.1.15")
    }
}
