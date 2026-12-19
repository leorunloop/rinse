import CryptoKit
import Foundation
import Testing

@testable import RinseUI

@Suite struct AppUpdateModelsTests {
    @Test func semanticVersionParsesAndComparesNumerically() throws {
        let v1 = try #require(SemanticVersion("0.1.9"))
        let v2 = try #require(SemanticVersion("v0.1.10"))
        let v3 = try #require(SemanticVersion("  V0.2.0  "))

        #expect(v1 < v2)
        #expect(v2 < v3)
        #expect(v2.description == "0.1.10")
        #expect(SemanticVersion("0.1.14") == SemanticVersion("v0.1.14"))
    }

    @Test func semanticVersionRejectsDevAndInvalidStrings() {
        for raw in ["dev", "", "   ", "0.1", "0.1.14.1", "v", "0.1.a", "0.1.14-beta"] {
            #expect(SemanticVersion(raw) == nil)
        }
    }

    @Test func assetSelectorFollowsArchitecturePriorityAndExtractsChecksums() {
        let sourceZip = makeUpdateAsset("Source code (zip)", size: 100)
        let genericZip = makeUpdateAsset("Rinse-0.1.14.zip", size: 200)
        let armZip = makeUpdateAsset("Rinse-0.1.14-macos-arm64.zip", size: 300)
        let genericDMG = makeUpdateAsset("Rinse-0.1.14.dmg", size: 400)
        let universalDMG = makeUpdateAsset("Rinse-0.1.14-universal.dmg", size: 500)
        let armDMG = makeUpdateAsset("Rinse-0.1.14-macos-arm64.dmg", size: 600)
        let checksums = makeUpdateAsset("checksums.txt", size: 64)

        let tier1 = AppUpdateAssetSelector.select(
            from: [sourceZip, genericZip, armZip, genericDMG, universalDMG, armDMG, checksums],
            architecture: "arm64"
        )
        #expect(tier1.packageAsset?.name == armDMG.name)
        #expect(tier1.checksumsURL == checksums.browserDownloadURL)

        let tier2 = AppUpdateAssetSelector.select(
            from: [sourceZip, genericZip, armZip, genericDMG, universalDMG, checksums],
            architecture: "arm64"
        )
        #expect(tier2.packageAsset?.name == universalDMG.name)

        let tier3 = AppUpdateAssetSelector.select(
            from: [sourceZip, genericZip, armZip, genericDMG],
            architecture: "arm64"
        )
        #expect(tier3.packageAsset?.name == genericDMG.name)

        let tier4 = AppUpdateAssetSelector.select(
            from: [sourceZip, genericZip, armZip],
            architecture: "arm64"
        )
        #expect(tier4.packageAsset?.name == armZip.name)

        let tier5 = AppUpdateAssetSelector.select(from: [sourceZip, genericZip], architecture: "arm64")
        #expect(tier5.packageAsset?.name == genericZip.name)

        let sourceOnly = AppUpdateAssetSelector.select(from: [sourceZip], architecture: "arm64")
        #expect(sourceOnly.packageAsset == nil)
    }

    @Test func checksumParsesDigestAndChecksumsFileAndHashesStreamingFile() throws {
        let rawHex = String(repeating: "aB", count: 32)
        let expectedHex = rawHex.lowercased()
        #expect(AppUpdateChecksum.parseDigest("sha256:\(rawHex)") == expectedHex)
        #expect(AppUpdateChecksum.parseDigest("  \(rawHex)  ") == expectedHex)
        #expect(AppUpdateChecksum.parseDigest("sha256:short") == nil)
        #expect(AppUpdateChecksum.parseDigest(nil) == nil)

        let checksumsText = """
            \(expectedHex)  Rinse-0.1.14-macos-arm64.dmg
            \(String(repeating: "0", count: 64)) *Rinse-0.1.14-macos-arm64.zip
            """
        #expect(
            AppUpdateChecksum.parseChecksumsFile(checksumsText, filename: "Rinse-0.1.14-macos-arm64.dmg")
                == expectedHex
        )
        #expect(
            AppUpdateChecksum.parseChecksumsFile(checksumsText, filename: "Rinse-0.1.14-macos-arm64.zip")
                == String(repeating: "0", count: 64)
        )
        #expect(AppUpdateChecksum.parseChecksumsFile(checksumsText, filename: "missing.dmg") == nil)

        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("rinse-sha-test-\(UUID().uuidString).bin")
        defer { try? FileManager.default.removeItem(at: tempURL) }
        let payload = Data(repeating: 0x5A, count: 600_000)
        try payload.write(to: tempURL)

        let expectedStreamHex = SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined()
        #expect(try AppUpdateChecksum.sha256Hex(fileURL: tempURL) == expectedStreamHex)
    }
}

@MainActor
@Suite(.serialized) struct AppUpdateServiceAndModelTests {
    @Test func gitHubServiceReusesCachedReleaseOn304AndMapsErrors() async throws {
        let suiteName = "rinse.update.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let release = makeSampleRelease(tag: "v0.1.14", digest: nil)
        let releaseData = try JSONEncoder().encode(release)
        let transport = MockHTTPTransport()
        transport.responses = [
            .success(releaseData, statusCode: 200, headers: ["ETag": "\"release-v0.1.14\""]),
            .success(Data(), statusCode: 304, headers: [:]),
            .success(Data(), statusCode: 403, headers: ["X-RateLimit-Remaining": "0"]),
            .failure(URLError(.timedOut)),
        ]

        let service = GitHubUpdateService(
            transport: transport,
            userDefaults: defaults,
            currentVersionProvider: { "0.1.13" }
        )

        let first = try await service.fetchLatestRelease()
        #expect(!first.usedCachedETag)
        #expect(first.release == release)
        #expect(transport.recordedRequests[0].value(forHTTPHeaderField: "Accept") == "application/vnd.github+json")
        #expect(transport.recordedRequests[0].value(forHTTPHeaderField: "User-Agent") == "Rinse/0.1.13")
        #expect(transport.recordedRequests[0].value(forHTTPHeaderField: "If-None-Match") == nil)

        let second = try await service.fetchLatestRelease()
        #expect(second.usedCachedETag)
        #expect(second.release == release)
        #expect(transport.recordedRequests[1].value(forHTTPHeaderField: "If-None-Match") == "\"release-v0.1.14\"")

        await #expect(throws: AppUpdateError.rateLimited) {
            _ = try await service.fetchLatestRelease()
        }
        await #expect(throws: AppUpdateError.networkTimeout) {
            _ = try await service.fetchLatestRelease()
        }
    }

    @Test func downloaderVerifiesChecksumsAndReusesOrNumbersDownloads() async throws {
        let rootDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("rinse-dl-test-\(UUID().uuidString)")
        let downloadsDir = rootDir.appendingPathComponent("Downloads", isDirectory: true)
        let tempDir = rootDir.appendingPathComponent("Temp", isDirectory: true)
        try FileManager.default.createDirectory(at: downloadsDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: rootDir) }

        let packageBytes = Data("rinse-dmg-payload-0.1.14".utf8)
        let validHex = SHA256.hash(data: packageBytes).map { String(format: "%02x", $0) }.joined()
        let dmgURL = try #require(URL(string: "https://mock.rinse.test/Rinse-0.1.14-macos-arm64.dmg"))
        let checksumsURL = try #require(URL(string: "https://mock.rinse.test/checksums.txt"))
        let checksumsText = "\(validHex)  Rinse-0.1.14-macos-arm64.dmg\n"

        MockUpdateURLProtocol.handler = { request in
            if request.url == checksumsURL {
                let response = try #require(
                    HTTPURLResponse(url: checksumsURL, statusCode: 200, httpVersion: nil, headerFields: nil)
                )
                return (response, Data(checksumsText.utf8))
            }
            let response = try #require(
                HTTPURLResponse(
                    url: dmgURL,
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: ["Content-Length": "\(packageBytes.count)"]
                )
            )
            return (response, packageBytes)
        }

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockUpdateURLProtocol.self]
        let downloader = URLSessionUpdateDownloader(
            downloadsDirectory: downloadsDir,
            temporaryDirectory: tempDir,
            sessionConfiguration: config,
            currentVersionProvider: { "0.1.13" }
        )

        let assetWithoutDigest = GitHubReleaseAsset(
            name: "Rinse-0.1.14-macos-arm64.dmg",
            size: UInt64(packageBytes.count),
            browserDownloadURL: dmgURL,
            digest: nil
        )
        let savedFirst = try await downloader.download(
            asset: assetWithoutDigest,
            checksumsURL: checksumsURL,
            onProgress: { _ in },
            onVerifying: {}
        )
        #expect(savedFirst.lastPathComponent == "Rinse-0.1.14-macos-arm64.dmg")
        #expect(try Data(contentsOf: savedFirst) == packageBytes)

        let reused = try await downloader.download(
            asset: assetWithoutDigest,
            checksumsURL: checksumsURL,
            onProgress: { _ in },
            onVerifying: {}
        )
        #expect(reused == savedFirst)

        let userBytes = Data("unrelated-user-file".utf8)
        try userBytes.write(to: savedFirst)
        let numbered = try await downloader.download(
            asset: assetWithoutDigest,
            checksumsURL: checksumsURL,
            onProgress: { _ in },
            onVerifying: {}
        )
        #expect(numbered.lastPathComponent == "Rinse-0.1.14-macos-arm64 (2).dmg")
        #expect(try Data(contentsOf: savedFirst) == userBytes)
        #expect(try Data(contentsOf: numbered) == packageBytes)
    }

    @Test func downloaderCleansTempFileOnChecksumMismatch() async throws {
        let rootDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("rinse-dl-bad-\(UUID().uuidString)")
        let downloadsDir = rootDir.appendingPathComponent("Downloads", isDirectory: true)
        let tempDir = rootDir.appendingPathComponent("Temp", isDirectory: true)
        try FileManager.default.createDirectory(at: downloadsDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: rootDir) }

        let packageBytes = Data("corrupted-payload".utf8)
        let dmgURL = try #require(URL(string: "https://mock.rinse.test/Rinse-0.1.14-broken.dmg"))
        MockUpdateURLProtocol.handler = { _ in
            let response = try #require(
                HTTPURLResponse(url: dmgURL, statusCode: 200, httpVersion: nil, headerFields: nil)
            )
            return (response, packageBytes)
        }

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockUpdateURLProtocol.self]
        let downloader = URLSessionUpdateDownloader(
            downloadsDirectory: downloadsDir,
            temporaryDirectory: tempDir,
            sessionConfiguration: config,
            currentVersionProvider: { "0.1.13" }
        )

        let badAsset = GitHubReleaseAsset(
            name: "Rinse-0.1.14-broken.dmg",
            size: UInt64(packageBytes.count),
            browserDownloadURL: dmgURL,
            digest: "sha256:\(String(repeating: "f", count: 64))"
        )
        await #expect(throws: AppUpdateError.self) {
            _ = try await downloader.download(
                asset: badAsset,
                checksumsURL: nil,
                onProgress: { _ in },
                onVerifying: {}
            )
        }
        #expect(
            !FileManager.default.fileExists(
                atPath: downloadsDir.appendingPathComponent("Rinse-0.1.14-broken.dmg").path
            )
        )
        let leftoverTemp = try FileManager.default.contentsOfDirectory(atPath: tempDir.path)
        #expect(leftoverTemp.isEmpty)
    }

    @Test func modelHandlesUpToDateDevAnd304CacheStates() async {
        let release = makeSampleRelease(tag: "v0.1.14", digest: nil)
        let checker = FakeUpdateChecker(results: [
            .success(AppUpdateCheckResult(release: release, usedCachedETag: false)),
            .success(AppUpdateCheckResult(release: release, usedCachedETag: true)),
            .success(AppUpdateCheckResult(release: release, usedCachedETag: false)),
        ])

        let upToDateModel = AppUpdateModel(
            checker: checker,
            downloader: FakeUpdateDownloader(),
            workspace: FakeWorkspaceOpener(),
            currentVersionProvider: { "0.1.14" },
            architectureProvider: { "arm64" }
        )
        await upToDateModel.checkForUpdates()
        #expect(upToDateModel.state == .upToDate(current: "0.1.14", latest: "0.1.14"))
        #expect(!upToDateModel.lastCheckedUsedCachedETag)

        await upToDateModel.checkForUpdates()
        #expect(upToDateModel.state == .upToDate(current: "0.1.14", latest: "0.1.14"))
        #expect(upToDateModel.lastCheckedUsedCachedETag)

        let devModel = AppUpdateModel(
            checker: checker,
            downloader: FakeUpdateDownloader(),
            workspace: FakeWorkspaceOpener(),
            currentVersionProvider: { "dev" },
            architectureProvider: { "arm64" }
        )
        await devModel.checkForUpdates()
        if case .developmentBuild(let info) = devModel.state {
            #expect(info.currentVersion == "dev")
            #expect(info.latestVersion == "0.1.14")
        } else {
            Issue.record("开发版应进入 developmentBuild 状态")
        }
    }

    @Test func modelDownloadProgressVerifyFailureAndCancelTransitions() async {
        let expectedURL = URL(fileURLWithPath: "/tmp/Rinse-0.1.14-macos-arm64.dmg")
        let release = makeSampleRelease(tag: "v0.1.14", digest: "sha256:\(String(repeating: "a", count: 64))")
        let checker = FakeUpdateChecker(results: [
            .success(AppUpdateCheckResult(release: release, usedCachedETag: false))
        ])
        let downloader = FakeUpdateDownloader()
        downloader.mode = .succeed(destination: expectedURL)
        let workspace = FakeWorkspaceOpener()

        let model = AppUpdateModel(
            checker: checker,
            downloader: downloader,
            workspace: workspace,
            currentVersionProvider: { "0.1.13" },
            architectureProvider: { "arm64" },
            fileExists: { _ in true }
        )
        await model.checkForUpdates()
        guard case .available(let info) = model.state else {
            Issue.record("应进入 available 状态")
            return
        }

        await model.startDownload()
        #expect(model.state == .downloaded(info, fileURL: expectedURL))
        model.openDownloadedPackage()
        model.revealDownloadedPackage()
        model.openReleasesPage()
        #expect(workspace.openedURLs.contains(expectedURL))
        #expect(workspace.revealedURLs == [expectedURL])
        #expect(workspace.openedURLs.contains(release.htmlURL))

        downloader.mode = .fail(AppUpdateError.checksumMismatch(expected: "aa", actual: "bb"))
        let modelForFailure = AppUpdateModel(
            checker: FakeUpdateChecker(results: [
                .success(AppUpdateCheckResult(release: release, usedCachedETag: false))
            ]),
            downloader: downloader,
            workspace: workspace,
            currentVersionProvider: { "0.1.13" },
            architectureProvider: { "arm64" },
            fileExists: { _ in false }
        )
        await modelForFailure.checkForUpdates()
        await modelForFailure.startDownload()
        guard case .failed(let errorMessage, let failedRelease) = modelForFailure.state else {
            Issue.record("校验失败应进入 failed 状态")
            return
        }
        #expect(errorMessage.contains("SHA-256"))
        #expect(failedRelease == info)

        downloader.mode = .holdUntilCancelled
        let modelForCancel = AppUpdateModel(
            checker: FakeUpdateChecker(results: [
                .success(AppUpdateCheckResult(release: release, usedCachedETag: false))
            ]),
            downloader: downloader,
            workspace: workspace,
            currentVersionProvider: { "0.1.13" },
            architectureProvider: { "arm64" }
        )
        await modelForCancel.checkForUpdates()
        let downloadTask = Task { await modelForCancel.startDownload() }
        while !downloader.isWaitingForCancel {
            await Task.yield()
        }
        guard case .downloading(_, let progress) = modelForCancel.state else {
            Issue.record("取消前应处于 downloading 状态")
            return
        }
        #expect(progress.fractionCompleted == 0.5)
        modelForCancel.cancelDownload()
        await downloadTask.value
        #expect(modelForCancel.state == .available(info))
    }

    @Test func downloadedStateRevalidatesFileExistenceAndNewerReleases() async {
        let downloadedURL = URL(fileURLWithPath: "/tmp/Rinse-0.1.14-macos-arm64.dmg")
        let release14 = makeSampleRelease(tag: "v0.1.14", digest: "sha256:\(String(repeating: "a", count: 64))")
        let release15 = makeSampleRelease(tag: "v0.1.15", digest: "sha256:\(String(repeating: "b", count: 64))")
        let checker = FakeUpdateChecker(results: [
            .success(AppUpdateCheckResult(release: release14, usedCachedETag: false)),
            .success(AppUpdateCheckResult(release: release14, usedCachedETag: true)),
            .success(AppUpdateCheckResult(release: release15, usedCachedETag: false)),
        ])
        let downloader = FakeUpdateDownloader()
        downloader.mode = .succeed(destination: downloadedURL)
        let workspace = FakeWorkspaceOpener()
        let localFilePresent = LockedFlag(true)

        let model = AppUpdateModel(
            checker: checker,
            downloader: downloader,
            workspace: workspace,
            currentVersionProvider: { "0.1.13" },
            architectureProvider: { "arm64" },
            fileExists: { _ in localFilePresent.value }
        )
        await model.checkForUpdates()
        await model.startDownload()
        guard case .downloaded(let info14, fileURL: downloadedURL) = model.state else {
            Issue.record("应进入 downloaded 状态")
            return
        }

        // 同版本且文件仍在：重新检查保持就绪态。
        await model.checkForUpdates()
        #expect(model.state == .downloaded(info14, fileURL: downloadedURL))

        // 文件被删除后点打开：切到失败提示并保留重下入口。
        localFilePresent.value = false
        model.openDownloadedPackage()
        guard case .failed(let message, release: let retryRelease) = model.state else {
            Issue.record("缺失文件时应提示重新下载")
            return
        }
        #expect(message.contains("不存在"))
        #expect(retryRelease == info14)
        #expect(workspace.openedURLs.isEmpty)

        // 发布了更新版本：不再被旧已下载态卡住。
        await model.checkForUpdates()
        guard case .available(let info15) = model.state else {
            Issue.record("发现更高版本时应切到 available")
            return
        }
        #expect(info15.latestVersion == "0.1.15")
    }

    @Test func modelInstallAndRelaunchTransitionsAndFallbacks() async {
        let packageURL = URL(fileURLWithPath: "/tmp/Rinse-0.1.14-macos-arm64.dmg")
        let release = makeSampleRelease(tag: "v0.1.14", digest: "sha256:\(String(repeating: "a", count: 64))")
        let downloader = FakeUpdateDownloader()
        downloader.mode = .succeed(destination: packageURL)
        let workspace = FakeWorkspaceOpener()
        let installer = FakeUpdateInstaller(canInstallInPlace: true)

        let model = AppUpdateModel(
            checker: FakeUpdateChecker(results: [
                .success(AppUpdateCheckResult(release: release, usedCachedETag: false))
            ]),
            downloader: downloader,
            workspace: workspace,
            installer: installer,
            currentVersionProvider: { "0.1.13" },
            architectureProvider: { "arm64" },
            fileExists: { _ in true }
        )
        await model.checkForUpdates()
        await model.startDownload()
        guard case .downloaded(let info, fileURL: packageURL) = model.state else {
            Issue.record("应进入 downloaded 状态")
            return
        }

        installer.mode = .fail(AppUpdateInstallError.authorizationCancelled)
        await model.installDownloadedPackage()
        #expect(model.state == .downloaded(info, fileURL: packageURL))

        installer.mode = .succeed
        await model.installDownloadedPackage()
        #expect(installer.installedURLs == [packageURL, packageURL])
        #expect(model.state == .installing(info, fileURL: packageURL))

        let fallbackInstaller = FakeUpdateInstaller(canInstallInPlace: false)
        let fallbackModel = AppUpdateModel(
            checker: FakeUpdateChecker(results: [
                .success(AppUpdateCheckResult(release: release, usedCachedETag: false))
            ]),
            downloader: downloader,
            workspace: workspace,
            installer: fallbackInstaller,
            currentVersionProvider: { "0.1.13" },
            architectureProvider: { "arm64" },
            fileExists: { _ in true }
        )
        await fallbackModel.checkForUpdates()
        await fallbackModel.startDownload()
        await fallbackModel.installDownloadedPackage()
        #expect(fallbackInstaller.installedURLs.isEmpty)
        #expect(workspace.openedURLs == [packageURL])
    }
}
