import Foundation
import RinseContract

/// 用户级 LaunchAgent 的实际磁盘与 `launchctl` 实现。
package struct MacLaunchAgentManager: ScheduleAgentManaging {
    private static let label = "io.rinse.app.scheduled-scan"
    private static let launchctl = "/bin/launchctl"

    package init() {}

    package func sync(schedule: ScheduleConfig) async -> ScheduleAgentState {
        let plistURL = plistURL()
        if !schedule.enabled {
            _ = await runLaunchctl(["bootout", "gui/\(getuid())/\(Self.label)"])
            if FileManager.default.fileExists(atPath: plistURL.path) {
                do {
                    try FileManager.default.removeItem(at: plistURL)
                } catch {
                    return .failed(error.localizedDescription)
                }
            }
            return .disabled
        }
        guard let rinsed = rinsedExecutableURL() else {
            return .unavailable("请从打包后的 Rinse.app 启用定时扫描")
        }
        let interval = min(max(schedule.intervalHours, 24), 720) * 3_600
        if let existing = readPlist(at: plistURL),
            argumentsMatch(existing["ProgramArguments"], to: rinsed.path),
            intervalMatches(existing["StartInterval"], seconds: interval),
            await isLoaded()
        {
            return .active
        }
        _ = await runLaunchctl(["bootout", "gui/\(getuid())/\(Self.label)"])
        do {
            let parent = plistURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
            let stderrParent = stderrLogURL().deletingLastPathComponent()
            try FileManager.default.createDirectory(at: stderrParent, withIntermediateDirectories: true)
            let plist = plist(executable: rinsed.path, interval: interval)
            let data = try PropertyListSerialization.data(
                fromPropertyList: plist,
                format: .xml,
                options: 0
            )
            try data.write(to: plistURL, options: .atomic)
        } catch {
            return .failed(error.localizedDescription)
        }
        let result = await runLaunchctl(["bootstrap", "gui/\(getuid())", plistURL.path])
        return result.status == 0 ? .active : .failed(result.message)
    }

    package func currentState() async -> ScheduleAgentState {
        let plistURL = plistURL()
        guard FileManager.default.fileExists(atPath: plistURL.path) else {
            return .disabled
        }
        guard rinsedExecutableURL() != nil else {
            return .unavailable("请从打包后的 Rinse.app 启用定时扫描")
        }
        let loaded = await isLoaded()
        return loaded ? .active : .disabled
    }

    package func runOnceNow() async throws {
        guard let rinsed = rinsedExecutableURL() else {
            throw LaunchAgentError.unavailable("请从打包后的 Rinse.app 启用定时扫描")
        }
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = rinsed
                process.arguments = ["--once", "--force"]
                do {
                    try process.run()
                    process.waitUntilExit()
                    if process.terminationStatus == 0 {
                        continuation.resume()
                    } else {
                        continuation.resume(
                            throwing: LaunchAgentError.exitStatus(Int(process.terminationStatus))
                        )
                    }
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func rinsedExecutableURL() -> URL? {
        guard let directory = Bundle.main.executableURL?.deletingLastPathComponent() else {
            return nil
        }
        let url = directory.appendingPathComponent("rinsed")
        return FileManager.default.isExecutableFile(atPath: url.path) ? url : nil
    }

    private func plistURL() -> URL {
        homeDirectory()
            .appendingPathComponent("Library/LaunchAgents", isDirectory: true)
            .appendingPathComponent("\(Self.label).plist")
    }

    private func stderrLogURL() -> URL {
        homeDirectory().appendingPathComponent(
            "Library/Application Support/Rinse/rinsed.stderr.log"
        )
    }

    private func homeDirectory() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
    }

    private func plist(executable: String, interval: Int) -> [String: Any] {
        [
            "Label": Self.label,
            "ProgramArguments": [executable, "--once"],
            "StartInterval": interval,
            "RunAtLoad": false,
            "ProcessType": "Background",
            "LowPriorityIO": true,
            "Nice": 10,
            "StandardErrorPath": stderrLogURL().path,
        ]
    }

    private func readPlist(at url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url),
            let value = try? PropertyListSerialization.propertyList(
                from: data,
                options: [],
                format: nil
            )
        else { return nil }
        return value as? [String: Any]
    }

    private func argumentsMatch(_ value: Any?, to executable: String) -> Bool {
        guard let arguments = value as? [String] else { return false }
        return arguments == [executable, "--once"]
    }

    private func intervalMatches(_ value: Any?, seconds: Int) -> Bool {
        (value as? NSNumber)?.intValue == seconds
    }

    private func isLoaded() async -> Bool {
        let result = await runLaunchctl(["print", "gui/\(getuid())/\(Self.label)"])
        return result.status == 0
    }

    private func runLaunchctl(_ arguments: [String]) async -> (status: Int32, message: String) {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: Self.launchctlResult(arguments))
            }
        }
    }

    private static func launchctlResult(_ arguments: [String]) -> (status: Int32, message: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: launchctl)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardError = pipe
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            return (-1, error.localizedDescription)
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let message = String(decoding: data, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (process.terminationStatus, message.isEmpty ? "launchctl 执行失败" : message)
    }
}

/// `LaunchAgent` 管理错误。
package enum LaunchAgentError: LocalizedError, Sendable {
    case unavailable(String)
    case exitStatus(Int)

    package var errorDescription: String? {
        switch self {
        case .unavailable(let message): message
        case .exitStatus(let status): "后台试跑失败（退出码 \(status)）"
        }
    }
}
