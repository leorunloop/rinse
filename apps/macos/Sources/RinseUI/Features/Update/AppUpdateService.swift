import Foundation

/// 更新检查与下载的统一错误语义。
package enum AppUpdateError: LocalizedError, Equatable, Sendable {
    case rateLimited
    case networkTimeout
    case networkUnavailable
    case networkFailure(String)
    case unexpectedHTTPStatus(Int)
    case invalidResponse
    case missingChecksum
    case checksumMismatch(expected: String, actual: String)
    case fileSystemFailure(String)

    package var errorDescription: String? {
        switch self {
        case .rateLimited:
            return "GitHub 更新查询频次受限，请稍后再试或直接前往发布页"
        case .networkTimeout:
            return "连接 GitHub 超时，请稍后再试或直接前往发布页。"
        case .networkUnavailable:
            return "当前无法连接网络，请检查网络设置后重试。"
        case .networkFailure(let detail):
            return "网络请求失败：\(detail)"
        case .unexpectedHTTPStatus(let code):
            return "GitHub 返回异常状态（HTTP \(code)），请稍后再试或前往发布页。"
        case .invalidResponse:
            return "无法解析版本发布信息，请稍后再试或前往发布页。"
        case .missingChecksum:
            return "未找到安装包的 SHA-256 校验信息，已中止保存以确保安全。"
        case .checksumMismatch:
            return "安装包 SHA-256 校验未通过，已清理损坏的临时文件，请重试或前往发布页下载。"
        case .fileSystemFailure(let detail):
            return "保存安装包失败：\(detail)"
        }
    }

    static func mapNetworkError(_ error: any Error) -> AppUpdateError {
        if let updateError = error as? AppUpdateError {
            return updateError
        }
        if let urlError = error as? URLError {
            switch urlError.code {
            case .timedOut:
                return .networkTimeout
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed,
                .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed:
                return .networkUnavailable
            default:
                return .networkFailure(urlError.localizedDescription)
            }
        }
        return .networkFailure(error.localizedDescription)
    }
}

/// 最小 HTTP 数据请求抽象，便于单测注入 Mock，不引入额外遥测。
package protocol AppUpdateHTTPTransport: Sendable {
    func data(for request: URLRequest) async throws -> (Data, URLResponse)
}

/// 默认基于无持久缓存 `URLSession` 的只读请求传输实现。
package final class EphemeralHTTPTransport: AppUpdateHTTPTransport, @unchecked Sendable {
    private let session: URLSession

    package init(configuration: URLSessionConfiguration = .ephemeral) {
        self.session = URLSession(configuration: configuration)
    }

    deinit {
        session.finishTasksAndInvalidate()
    }

    package func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        try await session.data(for: request)
    }
}

/// 版本检查返回结果（包含是否命中 `304 Not Modified` 缓存）。
package struct AppUpdateCheckResult: Equatable, Sendable {
    package let release: GitHubRelease
    package let usedCachedETag: Bool

    package init(release: GitHubRelease, usedCachedETag: Bool = false) {
        self.release = release
        self.usedCachedETag = usedCachedETag
    }
}

/// 版本检查服务协议（便于单测注入假实现）。
package protocol AppUpdateChecking: Sendable {
    func fetchLatestRelease() async throws -> AppUpdateCheckResult
}

/// 线程安全的 `ETag` 与最近一次 `GitHubRelease` 缓存持久化容器。
private final class ReleaseETagCacheStore: @unchecked Sendable {
    private enum Key {
        static let etag = "rinse.update.latestRelease.etag"
        static let releaseData = "rinse.update.latestRelease.payload"
    }

    struct Entry {
        let etag: String
        let release: GitHubRelease
    }

    private let lock = NSLock()
    private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    func load() -> Entry? {
        lock.lock()
        defer { lock.unlock() }
        guard
            let etag = defaults.string(forKey: Key.etag),
            !etag.isEmpty,
            let data = defaults.data(forKey: Key.releaseData),
            let release = try? JSONDecoder().decode(GitHubRelease.self, from: data)
        else { return nil }
        return Entry(etag: etag, release: release)
    }

    func save(etag: String?, release: GitHubRelease) {
        lock.lock()
        defer { lock.unlock() }
        guard let encoded = try? JSONEncoder().encode(release) else { return }
        if let etag, !etag.isEmpty {
            defaults.set(etag, forKey: Key.etag)
            defaults.set(encoded, forKey: Key.releaseData)
        } else {
            defaults.removeObject(forKey: Key.etag)
            defaults.removeObject(forKey: Key.releaseData)
        }
    }
}

/// 基于 GitHub Releases API 的只读更新检查服务。
package final class GitHubUpdateService: AppUpdateChecking, @unchecked Sendable {
    package static let defaultEndpointString = "https://api.github.com/repos/leorunloop/rinse/releases/latest"
    private static let requestTimeoutSeconds: TimeInterval = 10

    private let endpointURL: URL?
    private let transport: any AppUpdateHTTPTransport
    private let cacheStore: ReleaseETagCacheStore
    private let currentVersionProvider: @Sendable () -> String

    package init(
        endpointURL: URL? = nil,
        transport: any AppUpdateHTTPTransport = EphemeralHTTPTransport(),
        userDefaults: UserDefaults = .standard,
        currentVersionProvider: @escaping @Sendable () -> String = { AppVersion.current }
    ) {
        self.endpointURL = endpointURL
        self.transport = transport
        self.cacheStore = ReleaseETagCacheStore(defaults: userDefaults)
        self.currentVersionProvider = currentVersionProvider
    }

    package func fetchLatestRelease() async throws -> AppUpdateCheckResult {
        guard let url = endpointURL ?? URL(string: Self.defaultEndpointString) else {
            throw AppUpdateError.invalidResponse
        }

        let cached = cacheStore.load()
        var request = URLRequest(url: url, timeoutInterval: Self.requestTimeoutSeconds)
        request.httpMethod = "GET"
        request.cachePolicy = .reloadIgnoringLocalCacheData
        // 仅发送必要头，绝不附带设备标识或本地信息。
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Rinse/\(currentVersionProvider())", forHTTPHeaderField: "User-Agent")
        if let cached {
            request.setValue(cached.etag, forHTTPHeaderField: "If-None-Match")
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await transport.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw AppUpdateError.mapNetworkError(error)
        }

        guard let http = response as? HTTPURLResponse else {
            throw AppUpdateError.invalidResponse
        }
        return try handleHTTPResponse(http, data: data, cached: cached)
    }

    private func handleHTTPResponse(
        _ http: HTTPURLResponse,
        data: Data,
        cached: ReleaseETagCacheStore.Entry?
    ) throws -> AppUpdateCheckResult {
        switch http.statusCode {
        case 304:
            guard let cached else { throw AppUpdateError.invalidResponse }
            return AppUpdateCheckResult(release: cached.release, usedCachedETag: true)
        case 200:
            guard let release = try? JSONDecoder().decode(GitHubRelease.self, from: data) else {
                throw AppUpdateError.invalidResponse
            }
            let etag = http.value(forHTTPHeaderField: "ETag")
            cacheStore.save(etag: etag, release: release)
            return AppUpdateCheckResult(release: release, usedCachedETag: false)
        case 429:
            throw AppUpdateError.rateLimited
        case 403:
            let remaining = http.value(forHTTPHeaderField: "X-RateLimit-Remaining")?.trimmingCharacters(
                in: .whitespacesAndNewlines
            )
            if remaining == nil || remaining == "0" {
                throw AppUpdateError.rateLimited
            }
            throw AppUpdateError.unexpectedHTTPStatus(403)
        default:
            throw AppUpdateError.unexpectedHTTPStatus(http.statusCode)
        }
    }
}
