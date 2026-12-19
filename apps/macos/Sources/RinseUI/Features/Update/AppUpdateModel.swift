import AppKit
import Foundation
import Observation

/// 外部文件与网页打开能力协议，便于单测替换。
@MainActor
package protocol AppUpdateWorkspaceOpening {
    @discardableResult
    func open(_ url: URL) -> Bool
    func revealInFinder(_ url: URL)
}

/// 默认系统桌面跳转实现。
@MainActor
package struct SystemAppUpdateWorkspaceOpener: AppUpdateWorkspaceOpening {
    package init() {}

    @discardableResult
    package func open(_ url: URL) -> Bool {
        NSWorkspace.shared.open(url)
    }

    package func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}

/// 应用内更新状态机：主窗口菜单栏与设置窗共享同一份实例。
@MainActor
@Observable
package final class AppUpdateModel {
    package enum State: Equatable, Sendable {
        case idle
        case checking
        case upToDate(current: String, latest: String)
        case developmentBuild(AppUpdateReleaseInfo)
        case available(AppUpdateReleaseInfo)
        case downloading(AppUpdateReleaseInfo, AppUpdateDownloadProgress)
        case verifying(AppUpdateReleaseInfo)
        case downloaded(AppUpdateReleaseInfo, fileURL: URL)
        case installing(AppUpdateReleaseInfo, fileURL: URL)
        case failed(message: String, release: AppUpdateReleaseInfo?)
    }

    package private(set) var state: State = .idle
    package var isPresentingSheet = false
    package private(set) var lastCheckedUsedCachedETag = false

    @ObservationIgnored private let checker: any AppUpdateChecking
    @ObservationIgnored private let downloader: any AppUpdateDownloading
    @ObservationIgnored private let workspace: any AppUpdateWorkspaceOpening
    @ObservationIgnored private let installer: any AppUpdateInstalling
    @ObservationIgnored private let currentVersionProvider: @Sendable () -> String
    @ObservationIgnored private let architectureProvider: @Sendable () -> String
    @ObservationIgnored private let fileExists: @Sendable (String) -> Bool

    @ObservationIgnored private var activeCheckTask: Task<Void, Never>?
    @ObservationIgnored private var activeDownloadTask: Task<Void, Never>?
    @ObservationIgnored private var activeInstallTask: Task<Void, Never>?
    @ObservationIgnored private var isDownloadCancelled = false

    package init(
        checker: any AppUpdateChecking = GitHubUpdateService(),
        downloader: any AppUpdateDownloading = URLSessionUpdateDownloader(),
        workspace: any AppUpdateWorkspaceOpening = SystemAppUpdateWorkspaceOpener(),
        installer: any AppUpdateInstalling = SystemAppUpdateInstaller(),
        currentVersionProvider: @escaping @Sendable () -> String = { AppVersion.current },
        architectureProvider: @escaping @Sendable () -> String = { AppUpdateAssetSelector.currentArchitecture },
        fileExists: @escaping @Sendable (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) {
        self.checker = checker
        self.downloader = downloader
        self.workspace = workspace
        self.installer = installer
        self.currentVersionProvider = currentVersionProvider
        self.architectureProvider = architectureProvider
        self.fileExists = fileExists
    }

    /// 是否正在执行网络检查、下载、校验或安装。
    package var isBusy: Bool {
        switch state {
        case .checking, .downloading, .verifying, .installing:
            true
        case .idle, .upToDate, .developmentBuild, .available, .downloaded, .failed:
            false
        }
    }

    /// 当前运行实例是否支持一键原地覆盖安装并重启。
    package var canInstallInPlace: Bool {
        installer.canInstallInPlace
    }

    /// 仅弹出更新窗口，不自动发起网络请求。
    package func presentSheet() {
        isPresentingSheet = true
    }

    /// 弹出更新窗口；空闲或非忙碌态时主动检查最新版本（已下载同版本且文件仍在时会自动保留就绪态）。
    package func presentAndCheck() {
        isPresentingSheet = true
        guard !isBusy else { return }
        activeCheckTask?.cancel()
        activeCheckTask = Task { [weak self] in
            await self?.checkForUpdates()
        }
    }

    /// 手动向 GitHub Releases 查询最新版本（不自动触发）。
    package func checkForUpdates() async {
        guard !isBusy else { return }
        let previousDownloaded: (tagName: String, fileURL: URL)? =
            if case .downloaded(let existing, fileURL: let url) = state {
                (existing.tagName, url)
            } else {
                nil
            }

        state = .checking
        do {
            let result = try await checker.fetchLatestRelease()
            let currentVersion = currentVersionProvider()
            let info = AppUpdateReleaseInfo.from(
                release: result.release,
                currentVersion: currentVersion,
                architecture: architectureProvider()
            )
            lastCheckedUsedCachedETag = result.usedCachedETag

            guard let latestSemVer = SemanticVersion(result.release.tagName) else {
                state = .failed(
                    message: "无法解析最新版本号（\(result.release.tagName)），请前往发布页查看。",
                    release: info
                )
                return
            }
            if let previousDownloaded,
                previousDownloaded.tagName == info.tagName,
                fileExists(previousDownloaded.fileURL.path)
            {
                state = .downloaded(info, fileURL: previousDownloaded.fileURL)
                return
            }
            guard let currentSemVer = SemanticVersion(currentVersion) else {
                state = .developmentBuild(info)
                return
            }
            if latestSemVer > currentSemVer {
                state = .available(info)
            } else {
                state = .upToDate(current: currentSemVer.description, latest: latestSemVer.description)
            }
        } catch is CancellationError {
            state = .idle
        } catch {
            state = .failed(message: error.localizedDescription, release: nil)
        }
    }

    /// 在后台任务中发起下载（供视图按钮直接调用）。
    package func beginDownload() {
        guard !isBusy else { return }
        activeDownloadTask?.cancel()
        activeDownloadTask = Task { [weak self] in
            await self?.startDownload()
        }
    }

    /// 下载并校验当前版本对应的安装包。
    package func startDownload() async {
        guard !isBusy, let release = downloadableRelease else { return }
        guard let asset = release.asset else {
            state = .failed(message: "当前版本未提供 macOS 安装包，请前往 GitHub 发布页手动下载。", release: release)
            return
        }

        isDownloadCancelled = false
        let initialProgress = AppUpdateDownloadProgress(
            receivedBytes: 0,
            expectedBytes: asset.size > 0 ? asset.size : nil,
            fractionCompleted: 0
        )
        state = .downloading(release, initialProgress)

        do {
            let fileURL = try await downloader.download(
                asset: asset,
                checksumsURL: release.checksumsURL,
                onProgress: { [weak self] progress in
                    guard let self, !self.isDownloadCancelled else { return }
                    if case .downloading(_, let current) = self.state {
                        guard progress.receivedBytes >= current.receivedBytes else { return }
                        self.state = .downloading(release, progress)
                    }
                },
                onVerifying: { [weak self] in
                    guard let self, !self.isDownloadCancelled else { return }
                    self.state = .verifying(release)
                }
            )
            guard !isDownloadCancelled else {
                state = readyState(for: release)
                return
            }
            state = .downloaded(release, fileURL: fileURL)
        } catch is CancellationError {
            state = readyState(for: release)
        } catch {
            if isDownloadCancelled {
                state = readyState(for: release)
            } else {
                state = .failed(message: error.localizedDescription, release: release)
            }
        }
    }

    /// 取消当前下载或校验，恢复到可下载态。
    package func cancelDownload() {
        isDownloadCancelled = true
        downloader.cancel()
        activeDownloadTask?.cancel()
        activeDownloadTask = nil
        switch state {
        case .downloading(let release, _), .verifying(let release):
            state = readyState(for: release)
        default:
            break
        }
    }

    /// 在后台任务中发起一键安装并重启（不支持原地安装时自动退回打开安装包）。
    package func beginInstall() {
        guard !isBusy else { return }
        activeInstallTask?.cancel()
        activeInstallTask = Task { [weak self] in
            await self?.installDownloadedPackage()
        }
    }

    /// 执行原地静默覆盖安装并重启新版；不支持原地安装时退回打开安装包。
    package func installDownloadedPackage() async {
        guard !isBusy, case .downloaded(let release, fileURL: let fileURL) = state else { return }
        guard fileExists(fileURL.path) else {
            state = .failed(message: "已下载的安装包不存在或已被移动，请重新下载。", release: release)
            return
        }
        guard installer.canInstallInPlace else {
            workspace.open(fileURL)
            return
        }

        state = .installing(release, fileURL: fileURL)
        do {
            try await installer.installAndRelaunch(packageURL: fileURL)
        } catch AppUpdateInstallError.authorizationCancelled {
            state = .downloaded(release, fileURL: fileURL)
        } catch is CancellationError {
            state = .downloaded(release, fileURL: fileURL)
        } catch {
            state = .failed(message: error.localizedDescription, release: release)
        }
    }

    /// 直接打开已下载校验通过的安装包（如挂载 DMG）。
    package func openDownloadedPackage() {
        guard case .downloaded(let release, fileURL: let fileURL) = state else { return }
        guard fileExists(fileURL.path) else {
            state = .failed(message: "已下载的安装包不存在或已被移动，请重新下载。", release: release)
            return
        }
        workspace.open(fileURL)
    }

    /// 在 Finder 中定位已下载的安装包。
    package func revealDownloadedPackage() {
        guard case .downloaded(let release, fileURL: let fileURL) = state else { return }
        guard fileExists(fileURL.path) else {
            state = .failed(message: "已下载的安装包不存在或已被移动，请重新下载。", release: release)
            return
        }
        workspace.revealInFinder(fileURL)
    }

    /// 打开对应版本的发布页或仓库 Releases 首页。
    package func openReleasesPage() {
        guard let targetURL = currentRelease?.htmlURL ?? AppVersion.releasesURL else { return }
        workspace.open(targetURL)
    }

    private var downloadableRelease: AppUpdateReleaseInfo? {
        switch state {
        case .available(let release), .developmentBuild(let release):
            release
        case .failed(_, release: let release):
            release
        default:
            nil
        }
    }

    private var currentRelease: AppUpdateReleaseInfo? {
        switch state {
        case .developmentBuild(let release), .available(let release), .downloading(let release, _),
            .verifying(let release), .downloaded(let release, _), .installing(let release, _):
            release
        case .failed(_, release: let release):
            release
        case .idle, .checking, .upToDate:
            nil
        }
    }

    private func readyState(for release: AppUpdateReleaseInfo) -> State {
        if SemanticVersion(release.currentVersion) == nil {
            return .developmentBuild(release)
        }
        return .available(release)
    }
}
