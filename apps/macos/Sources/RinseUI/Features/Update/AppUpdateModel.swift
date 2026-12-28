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
        FinderActions.reveal(url: url)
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

    private enum PreferenceKey {
        static let lastAutoCheckAt = "rinse.update.lastAutoCheckAt"
        static let lastNotifiedTag = "rinse.update.lastNotifiedTag"
    }

    package private(set) var state: State = .idle
    package var isPresentingSheet = false
    package private(set) var lastCheckedUsedCachedETag = false
    /// 后台静默检查首次发现新版本时暂存的轻提示载体（每个新版本仅触发一次）。
    package private(set) var pendingToastRelease: AppUpdateReleaseInfo?

    @ObservationIgnored private let checker: any AppUpdateChecking
    @ObservationIgnored private let downloader: any AppUpdateDownloading
    @ObservationIgnored private let workspace: any AppUpdateWorkspaceOpening
    @ObservationIgnored private let installer: any AppUpdateInstalling
    @ObservationIgnored private let userDefaults: UserDefaults
    @ObservationIgnored private let now: @MainActor () -> Date
    @ObservationIgnored private let autoCheckIntervalSeconds: TimeInterval
    @ObservationIgnored private let currentVersionProvider: @Sendable () -> String
    @ObservationIgnored private let architectureProvider: @Sendable () -> String
    @ObservationIgnored private let fileExists: @Sendable (String) -> Bool

    @ObservationIgnored private var activeCheckTask: Task<Void, Never>?
    @ObservationIgnored private var autoCheckTask: Task<Void, Never>?
    @ObservationIgnored private var activeDownloadTask: Task<Void, Never>?
    @ObservationIgnored private var activeInstallTask: Task<Void, Never>?
    @ObservationIgnored private var isAutoChecking = false
    @ObservationIgnored private var isDownloadCancelled = false

    package init(
        checker: any AppUpdateChecking = GitHubUpdateService(),
        downloader: any AppUpdateDownloading = URLSessionUpdateDownloader(),
        workspace: any AppUpdateWorkspaceOpening = SystemAppUpdateWorkspaceOpener(),
        installer: any AppUpdateInstalling = SystemAppUpdateInstaller(),
        userDefaults: UserDefaults = .standard,
        now: @escaping @MainActor () -> Date = Date.init,
        autoCheckIntervalSeconds: TimeInterval = 24 * 60 * 60,
        currentVersionProvider: @escaping @Sendable () -> String = { AppVersion.current },
        architectureProvider: @escaping @Sendable () -> String = { AppUpdateAssetSelector.currentArchitecture },
        fileExists: @escaping @Sendable (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) {
        self.checker = checker
        self.downloader = downloader
        self.workspace = workspace
        self.installer = installer
        self.userDefaults = userDefaults
        self.now = now
        self.autoCheckIntervalSeconds = autoCheckIntervalSeconds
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

    /// 存在可更新或已下载待安装的新版本时返回版本号，供顶栏圆点徽标读取。
    package var availableUpdateVersion: String? {
        switch state {
        case .available(let info), .downloaded(let info, _):
            info.latestVersion
        default:
            nil
        }
    }

    /// 关闭新版本顶部轻提示。
    package func dismissUpdateToast() {
        pendingToastRelease = nil
    }

    /// 仅弹出更新窗口，不自动发起网络请求。
    package func presentSheet() {
        pendingToastRelease = nil
        markCurrentAvailableReleaseNotified()
        isPresentingSheet = true
    }

    /// 弹出更新窗口；空闲或非忙碌态时主动检查最新版本（已下载同版本且文件仍在时会自动保留就绪态）。
    package func presentAndCheck() {
        pendingToastRelease = nil
        markCurrentAvailableReleaseNotified()
        isPresentingSheet = true
        guard !isBusy else { return }
        activeCheckTask?.cancel()
        activeCheckTask = Task { [weak self] in
            await self?.checkForUpdates()
        }
    }

    /// 启动后台静默更新检查循环：冷启动延迟片刻检查一次，之后按间隔周期复查。
    package func scheduleAutomaticCheck(initialDelaySeconds: Double = 3) {
        guard autoCheckTask == nil else { return }
        autoCheckTask = Task { [weak self] in
            if initialDelaySeconds > 0 {
                try? await Task.sleep(for: .seconds(initialDelaySeconds))
            }
            while !Task.isCancelled {
                guard let self else { return }
                await self.checkForUpdatesSilentlyIfNeeded()
                let interval = max(60, self.autoCheckIntervalSeconds)
                try? await Task.sleep(for: .seconds(interval))
            }
        }
    }

    /// 静默检查更新：受 24 小时节流约束，失败静默忽略，首次发现新版本时触发一次顶部轻提示。
    package func checkForUpdatesSilentlyIfNeeded() async {
        guard !isBusy, !isAutoChecking else { return }
        let currentTimestamp = now().timeIntervalSince1970
        let lastCheckedAt = userDefaults.double(forKey: PreferenceKey.lastAutoCheckAt)
        if lastCheckedAt > 0, currentTimestamp - lastCheckedAt < autoCheckIntervalSeconds {
            return
        }
        let currentVersion = currentVersionProvider()
        guard SemanticVersion(currentVersion) != nil else { return }
        let previousDownloaded = currentDownloadedRecord

        isAutoChecking = true
        defer { isAutoChecking = false }

        do {
            let result = try await checker.fetchLatestRelease()
            applyFetchedRelease(
                result,
                currentVersion: currentVersion,
                previousDownloaded: previousDownloaded,
                isSilent: true
            )
        } catch {
            // 后台静默检查失败不打扰用户，也不记录检查时间戳以便下次重试。
        }
    }

    /// 手动向 GitHub Releases 查询最新版本。
    package func checkForUpdates() async {
        guard !isBusy else { return }
        let previousDownloaded = currentDownloadedRecord

        state = .checking
        do {
            let result = try await checker.fetchLatestRelease()
            applyFetchedRelease(
                result,
                currentVersion: currentVersionProvider(),
                previousDownloaded: previousDownloaded,
                isSilent: false
            )
        } catch is CancellationError {
            state = .idle
        } catch {
            state = .failed(message: error.localizedDescription, release: nil)
        }
    }

    private var currentDownloadedRecord: (tagName: String, fileURL: URL)? {
        if case .downloaded(let existing, fileURL: let url) = state {
            (existing.tagName, url)
        } else {
            nil
        }
    }

    private func applyFetchedRelease(
        _ result: AppUpdateCheckResult,
        currentVersion: String,
        previousDownloaded: (tagName: String, fileURL: URL)?,
        isSilent: Bool
    ) {
        let info = AppUpdateReleaseInfo.from(
            release: result.release,
            currentVersion: currentVersion,
            architecture: architectureProvider()
        )
        lastCheckedUsedCachedETag = result.usedCachedETag
        userDefaults.set(now().timeIntervalSince1970, forKey: PreferenceKey.lastAutoCheckAt)

        guard let latestSemVer = SemanticVersion(result.release.tagName) else {
            if !isSilent {
                state = .failed(
                    message: "无法解析最新版本号（\(result.release.tagName)），请前往发布页查看。",
                    release: info
                )
            }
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
            if !isSilent {
                state = .developmentBuild(info)
            }
            return
        }
        if latestSemVer > currentSemVer {
            state = .available(info)
            if isSilent, !isPresentingSheet,
                userDefaults.string(forKey: PreferenceKey.lastNotifiedTag) != info.tagName
            {
                userDefaults.set(info.tagName, forKey: PreferenceKey.lastNotifiedTag)
                pendingToastRelease = info
            }
        } else {
            state = .upToDate(current: currentSemVer.description, latest: latestSemVer.description)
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

    private func markCurrentAvailableReleaseNotified() {
        switch state {
        case .available(let info), .downloaded(let info, _):
            userDefaults.set(info.tagName, forKey: PreferenceKey.lastNotifiedTag)
        default:
            break
        }
    }
}
