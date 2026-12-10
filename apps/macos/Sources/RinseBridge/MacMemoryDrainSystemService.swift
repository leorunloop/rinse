import AppKit
import Foundation
import RinseContract

/// 真实的内存释放系统动作：窗口探测 + 温和退出 + 激活应用。
package struct MacMemoryDrainSystemService: MemoryDrainSystemService {
    /// 轮询间隔。
    private static let pollInterval: Duration = .milliseconds(200)

    package init() {}

    package func probeRunningApps() -> [Int32: RunningAppOccupancy] {
        WindowOccupancyProbe.probe()
    }

    package func gentlyTerminateApps(
        _ targets: [DrainQuitTarget],
        timeout: Duration
    ) async -> [DrainExitOutcome] {
        await Self.terminate(targets, timeout: timeout, pollInterval: Self.pollInterval)
    }

    package func activateApp(pid: Int32, bundleID: String?) {
        DispatchQueue.main.async {
            let app = Self.locate(pid: pid, bundleID: bundleID)
            _ = app?.activate()
        }
    }

    /// 在主线程完成定位与 `terminate()`，再按 200 ms 轮询 `isTerminated`。
    @MainActor
    private static func terminate(
        _ targets: [DrainQuitTarget],
        timeout: Duration,
        pollInterval: Duration
    ) async -> [DrainExitOutcome] {
        var pending: [(DrainQuitTarget, NSRunningApplication)] = []
        var outcomes: [DrainExitOutcome] = []
        let apps = NSWorkspace.shared.runningApplications

        for target in targets {
            let app = locate(pid: target.primaryPID, bundleID: target.bundleID, in: apps)
            guard let app else {
                outcomes.append(outcome(target, status: .alreadyExited))
                continue
            }
            if app.isTerminated {
                outcomes.append(outcome(target, status: .alreadyExited))
                continue
            }
            guard app.terminate() else {
                outcomes.append(outcome(target, status: .failed("应用拒绝退出或无权操作")))
                continue
            }
            pending.append((target, app))
        }

        let deadline = ContinuousClock.now + timeout
        while !pending.isEmpty, ContinuousClock.now < deadline {
            try? await Task.sleep(for: pollInterval)
            let running = NSWorkspace.shared.runningApplications
            var stillPending: [(DrainQuitTarget, NSRunningApplication)] = []
            for (target, app) in pending {
                let stillPresent =
                    locate(
                        pid: target.primaryPID,
                        bundleID: target.bundleID,
                        in: running
                    ) != nil
                if Self.hasExited(appTerminated: app.isTerminated, stillPresent: stillPresent) {
                    outcomes.append(outcome(target, status: .exited))
                } else {
                    stillPending.append((target, app))
                }
            }
            pending = stillPending
        }
        for (target, _) in pending {
            outcomes.append(outcome(target, status: .waitingForSave))
        }
        return outcomes
    }

    /// 判定一个目标是否已经退出：`isTerminated` 为真，或已从运行列表消失。
    ///
    /// 单独抽成纯函数，避免轮询里把「对象还在但已终止」和「对象已消失」两种退出路径
    /// 写成两个容易漏掉的分支。
    package static func hasExited(appTerminated: Bool, stillPresent: Bool) -> Bool {
        appTerminated || !stillPresent
    }

    @MainActor
    private static func locate(
        pid: Int32,
        bundleID: String?,
        in apps: [NSRunningApplication]? = nil
    ) -> NSRunningApplication? {
        let running = apps ?? NSWorkspace.shared.runningApplications
        if let app = running.first(where: { $0.processIdentifier == pid }) {
            return app
        }
        guard let bundleID else { return nil }
        return running.first { $0.bundleIdentifier == bundleID }
    }

    @MainActor
    private static func outcome(
        _ target: DrainQuitTarget,
        status: DrainExitStatus
    ) -> DrainExitOutcome {
        DrainExitOutcome(
            id: target.groupID,
            name: target.name,
            primaryPID: target.primaryPID,
            bundleID: target.bundleID,
            footprintBytes: target.footprintBytes,
            status: status
        )
    }
}
