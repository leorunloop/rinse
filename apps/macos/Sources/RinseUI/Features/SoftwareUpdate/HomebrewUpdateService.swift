import Foundation
import os

/// `brew outdated --cask --json=v2` 中一条 Cask 记录。
package struct HomebrewOutdatedCask: Decodable, Equatable, Sendable {
    /// 用于升级的本地 cask 名。
    package let token: String
    /// Brew 返回的最新版本。
    package let currentVersion: String

    /// 创建解码结果。
    package init(token: String, currentVersion: String) {
        self.token = token
        self.currentVersion = currentVersion
    }

    private enum CodingKeys: String, CodingKey {
        case token = "name"
        case currentVersion = "current_version"
    }
}

/// 从 `brew upgrade --cask` 输出解析出的真实执行阶段。
package enum HomebrewUpgradeStage: String, Equatable, Sendable {
    case downloading
    case installing
    case cleaningUp

    /// 供行内右侧展示的简短阶段文案。
    package var label: String {
        switch self {
        case .downloading: "正在下载…"
        case .installing: "正在安装…"
        case .cleaningUp: "正在清理…"
        }
    }

    /// 从单行输出识别阶段；无法匹配时返回 `nil`。
    package static func parse(line: String) -> HomebrewUpgradeStage? {
        let lower = line.lowercased()
        if lower.contains("==> downloading") || lower.contains("already downloaded") {
            return .downloading
        }
        if lower.contains("==> installing cask")
            || lower.contains("==> moving app")
            || lower.contains("==> linking")
        {
            return .installing
        }
        if lower.contains("==> purging")
            || lower.contains("==> removing")
            || lower.contains("==> cleaning up")
        {
            return .cleaningUp
        }
        return nil
    }
}

/// Homebrew Cask 的过期查询与升级入口。
package protocol HomebrewUpdating: Sendable {
    /// 返回已找到的 brew 路径，未安装时返回 `nil`。
    func locateBrew() -> String?
    /// 查询需要升级的 Cask。
    func outdatedCasks() async throws -> [HomebrewOutdatedCask]
    /// 升级指定的 Cask，并在识别到阶段变化时通过 `onStage` 回调通知。
    func upgradeCask(
        _ caskName: String,
        onStage: @escaping @Sendable (HomebrewUpgradeStage) -> Void
    ) async throws
}

/// Homebrew Cask 更新可能失败的方式。
package enum HomebrewUpdateError: LocalizedError, Equatable, Sendable {
    /// 检测到需要 sudo 的密码提示；复制命令后可在终端交互输入。
    case requiresAdminPassword(command: String)
    /// 子进程超过当前操作的时限。
    case timedOut
    /// 其他执行、退出码或结果解码失败。
    case failed(String)
    /// 没有检测到 brew。
    case homebrewMissing

    package var errorDescription: String? {
        switch self {
        case .requiresAdminPassword:
            "这个 Cask 需要管理员密码，不能在后台自动输入。请复制命令并在终端中完成升级。"
        case .timedOut:
            "Homebrew 操作超时，升级可能尚未完成。请稍后在软件更新页重试。"
        case .failed(let detail):
            detail
        case .homebrewMissing:
            "未检测到 Homebrew。请安装 Homebrew 后重试，或检查其是否位于默认安装位置。"
        }
    }
}

/// 通过独立进程调用 Homebrew，不要求控制台登录会话。子进程标准输入为 `/dev/null`。
package final class SystemHomebrewUpdateService: HomebrewUpdating, @unchecked Sendable {
    fileprivate static let path = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
    private static let candidates = ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"]
    private static let checkTimeout: TimeInterval = 30
    private static let upgradeTimeout: TimeInterval = 300
    private static let passwordMarkers = ["password:", "password for", "sudo: a terminal is required"]

    package init() {}

    package func locateBrew() -> String? {
        Self.candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    package func outdatedCasks() async throws -> [HomebrewOutdatedCask] {
        let output = try await run(["outdated", "--cask", "--json=v2"], timeout: Self.checkTimeout)
        return try Self.decodeOutdated(output)
    }

    package func upgradeCask(
        _ caskName: String,
        onStage: @escaping @Sendable (HomebrewUpgradeStage) -> Void
    ) async throws {
        _ = try await run(
            ["upgrade", "--cask", caskName],
            timeout: Self.upgradeTimeout,
            onStage: onStage
        )
    }

    /// 解析 brew 的结构化输出；空或非 JSON 文本按失败处理，不改写为成功结果。
    package static func decodeOutdated(_ output: String) throws -> [HomebrewOutdatedCask] {
        guard let data = output.data(using: .utf8), !data.isEmpty else {
            throw HomebrewUpdateError.failed("Homebrew 没有返回有效输出。")
        }
        do {
            return try JSONDecoder().decode(Payload.self, from: data).casks
        } catch {
            throw HomebrewUpdateError.failed("无法读取 Homebrew 返回的结果：\(error.localizedDescription)")
        }
    }

    private struct Payload: Decodable {
        let casks: [HomebrewOutdatedCask]
    }

    private func run(
        _ arguments: [String],
        timeout: TimeInterval,
        onStage: (@Sendable (HomebrewUpgradeStage) -> Void)? = nil
    ) async throws -> String {
        guard let brew = locateBrew() else { throw HomebrewUpdateError.homebrewMissing }
        return try await ProcessOperation(
            brew: brew,
            arguments: arguments,
            timeout: timeout,
            onStage: onStage
        ).run()
    }

    fileprivate static func needsAdmin(_ stderr: String) -> Bool {
        passwordMarkers.contains { stderr.localizedCaseInsensitiveContains($0) }
    }
}

/// 一次 brew 操作的生命周期：运行期间持续抽干管道防 64KB 缓冲死锁，超时后仅终止当前进程。
private final class ProcessOperation: @unchecked Sendable {
    private let process = Process()
    private let stdout = Pipe()
    private let stderr = Pipe()
    private let stdoutBuffer = OSAllocatedUnfairLock(initialState: Data())
    private let stderrBuffer = OSAllocatedUnfairLock(initialState: Data())
    private let arguments: [String]
    private let timeout: TimeInterval
    private let onStage: (@Sendable (HomebrewUpgradeStage) -> Void)?
    private let lastStage = OSAllocatedUnfairLock<HomebrewUpgradeStage?>(initialState: nil)

    init(
        brew: String,
        arguments: [String],
        timeout: TimeInterval,
        onStage: (@Sendable (HomebrewUpgradeStage) -> Void)? = nil
    ) {
        process.executableURL = URL(fileURLWithPath: brew)
        process.arguments = arguments
        self.arguments = arguments
        self.timeout = timeout
        self.onStage = onStage
    }

    func run() async throws -> String {
        var environment = ProcessInfo.processInfo.environment
        environment["HOMEBREW_NO_AUTO_UPDATE"] = "1"
        environment["PATH"] = SystemHomebrewUpdateService.path
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = stdout
        process.standardError = stderr
        let command = "brew " + arguments.joined(separator: " ")
        let result = await withTaskGroup(of: Outcome.self) { group in
            group.addTask { await self.waitForExit() }
            group.addTask {
                try? await Task.sleep(for: .seconds(self.timeout))
                return .timedOut
            }
            let first = await group.next() ?? .timedOut
            group.cancelAll()
            return first
        }
        switch result {
        case .exited(let status, let output, let errorText):
            guard status == 0 else {
                let message = errorText.trimmingCharacters(in: .whitespacesAndNewlines)
                if SystemHomebrewUpdateService.needsAdmin(message) {
                    throw HomebrewUpdateError.requiresAdminPassword(command: command)
                }
                throw HomebrewUpdateError.failed(message.isEmpty ? "brew 退出状态 \(status)" : message)
            }
            return output
        case .timedOut:
            if process.isRunning { process.terminate() }
            throw HomebrewUpdateError.timedOut
        case .launchFailed(let reason):
            throw HomebrewUpdateError.failed(reason)
        }
    }

    private func waitForExit() async -> Outcome {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                startDraining(stdout.fileHandleForReading, into: stdoutBuffer)
                startDraining(stderr.fileHandleForReading, into: stderrBuffer)
                process.terminationHandler = { [self] process in
                    let output = finishDraining(stdout.fileHandleForReading, buffer: stdoutBuffer)
                    let errorText = finishDraining(stderr.fileHandleForReading, buffer: stderrBuffer)
                    continuation.resume(returning: .exited(process.terminationStatus, output, errorText))
                }
                do {
                    try process.run()
                } catch {
                    stopHandles()
                    continuation.resume(returning: .launchFailed(error.localizedDescription))
                }
            }
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
    }

    private func startDraining(_ handle: FileHandle, into buffer: OSAllocatedUnfairLock<Data>) {
        handle.readabilityHandler = { [self] file in
            let chunk = file.availableData
            if chunk.isEmpty {
                file.readabilityHandler = nil
            } else {
                buffer.withLock { $0.append(chunk) }
                reportStageIfNeeded(from: chunk)
            }
        }
    }

    private func reportStageIfNeeded(from chunk: Data) {
        guard let onStage else { return }
        let text = String(decoding: chunk, as: UTF8.self)
        for line in text.split(whereSeparator: \.isNewline) {
            guard let stage = HomebrewUpgradeStage.parse(line: String(line)) else { continue }
            let changed = lastStage.withLock { current -> Bool in
                guard current != stage else { return false }
                current = stage
                return true
            }
            if changed { onStage(stage) }
        }
    }

    private func finishDraining(_ handle: FileHandle, buffer: OSAllocatedUnfairLock<Data>) -> String {
        handle.readabilityHandler = nil
        let remaining = handle.readDataToEndOfFile()
        handle.closeFile()
        let data = buffer.withLock { store -> Data in
            if !remaining.isEmpty { store.append(remaining) }
            return store
        }
        return String(decoding: data, as: UTF8.self)
    }

    private func stopHandles() {
        stdout.fileHandleForReading.readabilityHandler = nil
        stderr.fileHandleForReading.readabilityHandler = nil
        stdout.fileHandleForReading.closeFile()
        stderr.fileHandleForReading.closeFile()
    }

    private enum Outcome: Sendable {
        case exited(Int32, String, String)
        case timedOut
        case launchFailed(String)
    }
}
