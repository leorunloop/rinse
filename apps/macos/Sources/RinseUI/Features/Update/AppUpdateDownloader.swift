import Foundation

/// 安装包流式下载与校验协议（便于单测注入 Mock）。
package protocol AppUpdateDownloading: Sendable {
    func download(
        asset: GitHubReleaseAsset,
        checksumsURL: URL?,
        onProgress: @MainActor @Sendable @escaping (AppUpdateDownloadProgress) -> Void,
        onVerifying: @MainActor @Sendable @escaping () -> Void
    ) async throws -> URL
    func cancel()
}

/// 基于 `URLSessionDownloadDelegate` 的流式下载器：先写临时目录、SHA-256 校验通过后再落盘到 `~/Downloads`。
package final class URLSessionUpdateDownloader: AppUpdateDownloading, @unchecked Sendable {
    private let downloadsDirectory: URL
    private let temporaryDirectory: URL
    private let sessionConfiguration: URLSessionConfiguration
    private let currentVersionProvider: @Sendable () -> String

    private let lock = NSLock()
    private var activeDelegate: DownloadDelegate?
    private var activeSession: URLSession?
    private var isCancelled = false

    package init(
        downloadsDirectory: URL? = nil,
        temporaryDirectory: URL = FileManager.default.temporaryDirectory,
        sessionConfiguration: URLSessionConfiguration = .ephemeral,
        currentVersionProvider: @escaping @Sendable () -> String = { AppVersion.current }
    ) {
        self.downloadsDirectory =
            downloadsDirectory
            ?? FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads", isDirectory: true)
        self.temporaryDirectory = temporaryDirectory
        self.sessionConfiguration = sessionConfiguration
        self.currentVersionProvider = currentVersionProvider
    }

    package func cancel() {
        lock.lock()
        isCancelled = true
        let delegate = activeDelegate
        let session = activeSession
        lock.unlock()
        delegate?.cancel()
        session?.invalidateAndCancel()
    }

    package func download(
        asset: GitHubReleaseAsset,
        checksumsURL: URL?,
        onProgress: @MainActor @Sendable @escaping (AppUpdateDownloadProgress) -> Void,
        onVerifying: @MainActor @Sendable @escaping () -> Void
    ) async throws -> URL {
        resetCancellationFlag()

        let expectedSHA256 = try await resolveExpectedSHA256(for: asset, checksumsURL: checksumsURL)
        try Task.checkCancellation()
        if isCancelledState() { throw CancellationError() }

        let safeFilename = sanitizedFilename(asset.name)
        let primaryDestination = downloadsDirectory.appendingPathComponent(safeFilename)
        if let reusedURL = try await reuseExistingIfValid(
            at: primaryDestination,
            expectedSHA256: expectedSHA256,
            onVerifying: onVerifying
        ) {
            return reusedURL
        }

        let stagedTempURL = try await downloadToTemporaryFile(
            asset: asset,
            safeFilename: safeFilename,
            onProgress: onProgress
        )
        defer { try? FileManager.default.removeItem(at: stagedTempURL) }

        try Task.checkCancellation()
        if isCancelledState() { throw CancellationError() }

        await onVerifying()
        let actualSHA256 = try AppUpdateChecksum.sha256Hex(fileURL: stagedTempURL)
        guard actualSHA256 == expectedSHA256 else {
            throw AppUpdateError.checksumMismatch(expected: expectedSHA256, actual: actualSHA256)
        }

        try Task.checkCancellation()
        return try moveVerifiedFileToDownloads(
            from: stagedTempURL,
            filename: safeFilename,
            expectedSHA256: expectedSHA256
        )
    }

    private func resolveExpectedSHA256(for asset: GitHubReleaseAsset, checksumsURL: URL?) async throws -> String {
        if let digest = AppUpdateChecksum.parseDigest(asset.digest) {
            return digest
        }
        guard let checksumsURL else {
            throw AppUpdateError.missingChecksum
        }
        var request = URLRequest(url: checksumsURL, timeoutInterval: 10)
        request.httpMethod = "GET"
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("Rinse/\(currentVersionProvider())", forHTTPHeaderField: "User-Agent")

        let session = URLSession(configuration: sessionConfiguration)
        registerActiveSession(delegate: nil, session: session)
        defer {
            clearActiveSession()
            session.finishTasksAndInvalidate()
        }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if isCancelledState() {
                throw CancellationError()
            }
            throw AppUpdateError.mapNetworkError(error)
        }
        guard
            let http = response as? HTTPURLResponse,
            (200...299).contains(http.statusCode),
            let text = String(data: data, encoding: .utf8),
            let parsed = AppUpdateChecksum.parseChecksumsFile(text, filename: asset.name)
        else {
            throw AppUpdateError.missingChecksum
        }
        return parsed
    }

    private func reuseExistingIfValid(
        at destination: URL,
        expectedSHA256: String,
        onVerifying: @MainActor @Sendable @escaping () -> Void
    ) async throws -> URL? {
        guard FileManager.default.fileExists(atPath: destination.path) else {
            return nil
        }
        await onVerifying()
        guard let existingHex = try? AppUpdateChecksum.sha256Hex(fileURL: destination) else {
            return nil
        }
        return existingHex == expectedSHA256 ? destination : nil
    }

    private func downloadToTemporaryFile(
        asset: GitHubReleaseAsset,
        safeFilename: String,
        onProgress: @MainActor @Sendable @escaping (AppUpdateDownloadProgress) -> Void
    ) async throws -> URL {
        let stagingURL = temporaryDirectory.appendingPathComponent(
            "rinse-update-\(UUID().uuidString)-\(safeFilename)"
        )
        let delegate = DownloadDelegate(
            stagingURL: stagingURL,
            fallbackExpectedBytes: asset.size > 0 ? asset.size : nil,
            onProgress: onProgress
        )
        let session = URLSession(configuration: sessionConfiguration, delegate: delegate, delegateQueue: nil)
        registerActiveSession(delegate: delegate, session: session)

        defer {
            clearActiveSession()
            session.finishTasksAndInvalidate()
        }

        var request = URLRequest(url: asset.browserDownloadURL, timeoutInterval: 60)
        request.httpMethod = "GET"
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("Rinse/\(currentVersionProvider())", forHTTPHeaderField: "User-Agent")

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if isCancelledState() {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                let task = session.downloadTask(with: request)
                delegate.start(task: task, continuation: continuation)
                task.resume()
            }
        } onCancel: { [weak self] in
            self?.cancel()
        }
    }

    private func moveVerifiedFileToDownloads(
        from stagingURL: URL,
        filename: String,
        expectedSHA256: String
    ) throws -> URL {
        let fileManager = FileManager.default
        do {
            try fileManager.createDirectory(at: downloadsDirectory, withIntermediateDirectories: true)
            let primary = downloadsDirectory.appendingPathComponent(filename)
            if !fileManager.fileExists(atPath: primary.path) {
                try fileManager.moveItem(at: stagingURL, to: primary)
                return primary
            }
            if let existingHex = try? AppUpdateChecksum.sha256Hex(fileURL: primary), existingHex == expectedSHA256 {
                return primary
            }

            let nsName = filename as NSString
            let stem = nsName.deletingPathExtension
            let ext = nsName.pathExtension
            for index in 2...1_000 {
                let numberedName = ext.isEmpty ? "\(stem) (\(index))" : "\(stem) (\(index)).\(ext)"
                let candidate = downloadsDirectory.appendingPathComponent(numberedName)
                if !fileManager.fileExists(atPath: candidate.path) {
                    try fileManager.moveItem(at: stagingURL, to: candidate)
                    return candidate
                }
                if let hex = try? AppUpdateChecksum.sha256Hex(fileURL: candidate), hex == expectedSHA256 {
                    return candidate
                }
            }
            throw AppUpdateError.fileSystemFailure("下载目录存在过多同名文件，请清理后重试。")
        } catch let error as AppUpdateError {
            throw error
        } catch {
            throw AppUpdateError.fileSystemFailure(error.localizedDescription)
        }
    }

    private func sanitizedFilename(_ raw: String) -> String {
        let candidate = URL(fileURLWithPath: raw).lastPathComponent
        return candidate.isEmpty ? "Rinse-update.dmg" : candidate
    }

    private func resetCancellationFlag() {
        lock.lock()
        isCancelled = false
        lock.unlock()
    }

    private func isCancelledState() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return isCancelled
    }

    private func registerActiveSession(delegate: DownloadDelegate?, session: URLSession) {
        lock.lock()
        activeDelegate = delegate
        activeSession = session
        lock.unlock()
    }

    private func clearActiveSession() {
        lock.lock()
        activeDelegate = nil
        activeSession = nil
        lock.unlock()
    }
}

private final class DownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private static let progressThrottleSeconds: TimeInterval = 0.06

    private let stagingURL: URL
    private let fallbackExpectedBytes: UInt64?
    private let onProgress: @MainActor @Sendable (AppUpdateDownloadProgress) -> Void

    private let lock = NSLock()
    private var continuation: CheckedContinuation<URL, any Error>?
    private weak var activeTask: URLSessionDownloadTask?
    private var finishedFileURL: URL?
    private var stagingError: (any Error)?
    private var isCancelled = false
    private var lastReportedAt: TimeInterval = 0

    init(
        stagingURL: URL,
        fallbackExpectedBytes: UInt64?,
        onProgress: @MainActor @Sendable @escaping (AppUpdateDownloadProgress) -> Void
    ) {
        self.stagingURL = stagingURL
        self.fallbackExpectedBytes = fallbackExpectedBytes
        self.onProgress = onProgress
    }

    func start(task: URLSessionDownloadTask, continuation: CheckedContinuation<URL, any Error>) {
        lock.lock()
        if isCancelled {
            lock.unlock()
            task.cancel()
            continuation.resume(throwing: CancellationError())
            return
        }
        self.activeTask = task
        self.continuation = continuation
        lock.unlock()
    }

    func cancel() {
        lock.lock()
        isCancelled = true
        let task = activeTask
        let pending = continuation
        continuation = nil
        lock.unlock()
        task?.cancel()
        pending?.resume(throwing: CancellationError())
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        let received = UInt64(max(0, totalBytesWritten))
        let expected: UInt64? =
            totalBytesExpectedToWrite > 0
            ? UInt64(totalBytesExpectedToWrite)
            : fallbackExpectedBytes
        let isFinished = expected.map { received >= $0 } ?? false
        let now = ProcessInfo.processInfo.systemUptime
        let shouldEmit: Bool = lock.withLock {
            guard !isCancelled else { return false }
            if isFinished || now - lastReportedAt >= Self.progressThrottleSeconds {
                lastReportedAt = now
                return true
            }
            return false
        }
        guard shouldEmit else { return }

        let fraction: Double? =
            if let expected, expected > 0 {
                min(1.0, max(0.0, Double(received) / Double(expected)))
            } else {
                nil
            }
        let progress = AppUpdateDownloadProgress(
            receivedBytes: received,
            expectedBytes: expected,
            fractionCompleted: fraction
        )
        Task { @MainActor [onProgress] in
            onProgress(progress)
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        let fileManager = FileManager.default
        do {
            try? fileManager.removeItem(at: stagingURL)
            try fileManager.moveItem(at: location, to: stagingURL)
            lock.lock()
            finishedFileURL = stagingURL
            lock.unlock()
        } catch {
            lock.lock()
            stagingError = AppUpdateError.fileSystemFailure(error.localizedDescription)
            lock.unlock()
        }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: (any Error)?
    ) {
        lock.lock()
        let pending = continuation
        continuation = nil
        let cancelled = isCancelled
        let staged = finishedFileURL
        let moveError = stagingError
        lock.unlock()

        guard let pending else { return }

        if cancelled {
            try? FileManager.default.removeItem(at: stagingURL)
            pending.resume(throwing: CancellationError())
            return
        }
        if let error {
            try? FileManager.default.removeItem(at: stagingURL)
            if let urlError = error as? URLError, urlError.code == .cancelled {
                pending.resume(throwing: CancellationError())
            } else {
                pending.resume(throwing: AppUpdateError.mapNetworkError(error))
            }
            return
        }
        if let http = task.response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            try? FileManager.default.removeItem(at: stagingURL)
            pending.resume(throwing: AppUpdateError.unexpectedHTTPStatus(http.statusCode))
            return
        }
        if let moveError {
            try? FileManager.default.removeItem(at: stagingURL)
            pending.resume(throwing: moveError)
            return
        }
        guard let staged else {
            pending.resume(throwing: AppUpdateError.invalidResponse)
            return
        }
        pending.resume(returning: staged)
    }
}
