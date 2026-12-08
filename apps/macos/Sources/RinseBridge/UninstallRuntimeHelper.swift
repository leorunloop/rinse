import AppKit
import Darwin
import Foundation
import RinseContract

/// 卸载前/后的用户域收尾：进程退出、用户 LaunchAgent bootout、偏好缓存刷新。
package enum UninstallRuntimeHelper {
    private static let pollInterval: Duration = .milliseconds(150)
    private static let maxPollRounds = 20

    /// 先请求运行中进程优雅退出；轮询等待最多 3 秒（全部提前退出则立即返回），超时后按需强退。
    ///
    /// 同时覆盖 GUI 应用（`NSRunningApplication`）与无 GUI 的同用户后台 Helper（`SIGTERM`/`SIGKILL`）。
    package static func terminate(
        processes: [RunningAppProcess],
        forceAfterTimeout: Bool
    ) async {
        guard !processes.isEmpty else { return }

        let pids = processes.map { pid_t($0.pid) }
        var guiApps: [pid_t: NSRunningApplication] = [:]
        for pid in pids {
            if let app = NSRunningApplication(processIdentifier: pid) {
                guiApps[pid] = app
                _ = app.terminate()
            } else {
                _ = Darwin.kill(pid, SIGTERM)
            }
        }

        for _ in 0..<maxPollRounds {
            if allExited(pids: pids, guiApps: guiApps) {
                return
            }
            try? await Task.sleep(for: pollInterval)
        }

        guard forceAfterTimeout else { return }
        for pid in pids where isStillRunning(pid: pid, guiApp: guiApps[pid]) {
            if let app = guiApps[pid] {
                _ = app.forceTerminate()
            } else {
                _ = Darwin.kill(pid, SIGKILL)
            }
        }
    }

    /// 对用户级 LaunchAgent 执行 `launchctl bootout gui/<uid>`；失败不阻断卸载。
    package static func bootoutUserLaunchAgents(_ plists: [String]) {
        let uid = getuid()
        for plist in plists {
            run(
                executable: "/bin/launchctl",
                arguments: ["bootout", "gui/\(uid)", plist]
            )
        }
    }

    /// 删除偏好 domain，触发 `cfprefsd` 丢弃内存缓存；失败不影响文件已移走的事实。
    package static func refreshPreferences(_ domains: [String]) {
        for domain in domains {
            run(executable: "/usr/bin/defaults", arguments: ["delete", domain])
        }
    }

    private static func allExited(
        pids: [pid_t],
        guiApps: [pid_t: NSRunningApplication]
    ) -> Bool {
        pids.allSatisfy { !isStillRunning(pid: $0, guiApp: guiApps[$0]) }
    }

    private static func isStillRunning(pid: pid_t, guiApp: NSRunningApplication?) -> Bool {
        if let guiApp {
            return !guiApp.isTerminated
        }
        if Darwin.kill(pid, 0) == 0 {
            return true
        }
        return errno != ESRCH
    }

    private static func run(executable: String, arguments: [String]) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            // 非致命：服务本来就没注册、或系统工具缺失时，继续完成文件卸载。
        }
    }
}
