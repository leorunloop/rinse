import AppKit
import Darwin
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

    package func resetSubprocess(pid: Int32) async -> SubprocessResetStatus {
        guard pid > 0, pid != Darwin.getpid() else {
            return .failed("不可结束当前进程或无效 PID")
        }
        if Darwin.kill(pid, SIGTERM) != 0 {
            let code = errno
            if code == ESRCH { return .alreadyExited }
            if code == EPERM { return .failed("无权限结束该进程") }
            return .failed("发送温和结束信号失败（errno \(code)）")
        }

        if await waitForExit(pid: pid, timeout: .seconds(2)) {
            return .terminated
        }

        if Darwin.kill(pid, SIGKILL) != 0 {
            let code = errno
            if code == ESRCH { return .terminated }
            if code == EPERM { return .failed("无权限强制结束该进程") }
            return .failed("发送强制结束信号失败（errno \(code)）")
        }
        let exited = await waitForExit(pid: pid, timeout: .milliseconds(500))
        return exited ? .terminated : .failed("进程仍在运行，无法结束")
    }

    package func reclaimSystemCaches() async -> SystemCacheReclaimStatus {
        await SystemMemoryReclaimer.execute()
    }

    /// 在超时内轮询进程是否消失。
    private func waitForExit(pid: Int32, timeout: Duration) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(100))
            if !isAlive(pid: pid) { return true }
        }
        return !isAlive(pid: pid)
    }

    /// `kill(pid, 0)` 只做存在性探测，不发送信号。
    private func isAlive(pid: Int32) -> Bool {
        if Darwin.kill(pid, 0) == 0 { return true }
        return errno != ESRCH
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
