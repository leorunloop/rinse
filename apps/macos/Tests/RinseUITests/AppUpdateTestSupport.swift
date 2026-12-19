import Foundation

@testable import RinseUI

func makeUpdateAsset(_ name: String, size: UInt64, digest: String? = nil) -> GitHubReleaseAsset {
    GitHubReleaseAsset(
        name: name,
        size: size,
        browserDownloadURL: URL(fileURLWithPath: "/tmp/\(name)"),
        digest: digest
    )
}

func makeSampleRelease(tag: String, digest: String?) -> GitHubRelease {
    GitHubRelease(
        tagName: tag,
        name: "Rinse \(tag)",
        body: "- 修复若干问题",
        htmlURL: URL(fileURLWithPath: "/tmp/releases/\(tag)"),
        publishedAt: "2026-12-18T00:00:00Z",
        assets: [
            makeUpdateAsset("Rinse-0.1.14-macos-arm64.dmg", size: 5_200_000, digest: digest),
            makeUpdateAsset("checksums.txt", size: 128),
        ]
    )
}

final class MockHTTPTransport: AppUpdateHTTPTransport, @unchecked Sendable {
    enum Step {
        case success(Data, statusCode: Int, headers: [String: String])
        case failure(any Error)
    }

    var responses: [Step] = []
    private(set) var recordedRequests: [URLRequest] = []
    private let lock = NSLock()

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        let step: Step = lock.withLock {
            recordedRequests.append(request)
            return responses.removeFirst()
        }
        switch step {
        case .success(let data, let statusCode, let headers):
            let url = request.url ?? URL(fileURLWithPath: "/tmp")
            let response = HTTPURLResponse(
                url: url,
                statusCode: statusCode,
                httpVersion: nil,
                headerFields: headers
            )
            guard let response else { throw AppUpdateError.invalidResponse }
            return (data, response)
        case .failure(let error):
            throw error
        }
    }
}

final class MockUpdateURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: (@Sendable (URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

final class FakeUpdateChecker: AppUpdateChecking, @unchecked Sendable {
    private var results: [Result<AppUpdateCheckResult, any Error>]
    private let lock = NSLock()

    init(results: [Result<AppUpdateCheckResult, any Error>]) {
        self.results = results
    }

    func fetchLatestRelease() async throws -> AppUpdateCheckResult {
        let next = lock.withLock {
            results.count > 1 ? results.removeFirst() : results[0]
        }
        return try next.get()
    }
}

final class FakeUpdateDownloader: AppUpdateDownloading, @unchecked Sendable {
    enum Mode {
        case succeed(destination: URL)
        case fail(any Error)
        case holdUntilCancelled
    }

    var mode: Mode = .succeed(destination: URL(fileURLWithPath: "/tmp/dummy.dmg"))
    private let lock = NSLock()
    private var continuation: CheckedContinuation<URL, any Error>?
    private(set) var isWaitingForCancel = false

    func download(
        asset: GitHubReleaseAsset,
        checksumsURL: URL?,
        onProgress: @MainActor @Sendable @escaping (AppUpdateDownloadProgress) -> Void,
        onVerifying: @MainActor @Sendable @escaping () -> Void
    ) async throws -> URL {
        switch mode {
        case .succeed(let destination):
            await onProgress(
                AppUpdateDownloadProgress(receivedBytes: 2_600_000, expectedBytes: 5_200_000, fractionCompleted: 0.5)
            )
            await onVerifying()
            return destination
        case .fail(let error):
            await onVerifying()
            throw error
        case .holdUntilCancelled:
            await onProgress(
                AppUpdateDownloadProgress(receivedBytes: 2_600_000, expectedBytes: 5_200_000, fractionCompleted: 0.5)
            )
            return try await withCheckedThrowingContinuation { cont in
                lock.withLock {
                    continuation = cont
                    isWaitingForCancel = true
                }
            }
        }
    }

    func cancel() {
        let pending: CheckedContinuation<URL, any Error>? = lock.withLock {
            isWaitingForCancel = false
            let c = continuation
            continuation = nil
            return c
        }
        pending?.resume(throwing: CancellationError())
    }
}

@MainActor
final class FakeWorkspaceOpener: AppUpdateWorkspaceOpening {
    private(set) var openedURLs: [URL] = []
    private(set) var revealedURLs: [URL] = []

    @discardableResult
    func open(_ url: URL) -> Bool {
        openedURLs.append(url)
        return true
    }

    func revealInFinder(_ url: URL) {
        revealedURLs.append(url)
    }
}

final class FakeUpdateInstaller: AppUpdateInstalling, @unchecked Sendable {
    enum Mode {
        case succeed
        case fail(any Error)
    }

    var canInstallInPlace: Bool
    var mode: Mode = .succeed
    private let lock = NSLock()
    private(set) var installedURLs: [URL] = []

    init(canInstallInPlace: Bool = true) {
        self.canInstallInPlace = canInstallInPlace
    }

    func installAndRelaunch(packageURL: URL) async throws {
        lock.withLock { installedURLs.append(packageURL) }
        switch mode {
        case .succeed:
            return
        case .fail(let error):
            throw error
        }
    }
}

final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: Bool

    init(_ initialValue: Bool) {
        self.storage = initialValue
    }

    var value: Bool {
        get { lock.withLock { storage } }
        set { lock.withLock { storage = newValue } }
    }
}
