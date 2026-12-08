import Foundation
import RinseContract
import os

/// 纯内存系统服务：记录调用顺序，并返回测试摆好的提权结果。
final class FakeUninstallSystemService: UninstallSystemService, @unchecked Sendable {
    private struct State: Sendable {
        var events: [String] = []
        var terminatedProcesses: [RunningAppProcess] = []
        var forceQuit = false
        var bootoutPlists: [String] = []
        var preferenceDomains: [String] = []
        var privilegedActions: [PrivilegedAction] = []
        var restoreActions: [PrivilegedRestoreAction] = []
        var privilegedResult = PrivilegedExecutionResult(outcomes: [], cancelled: false)
        var restoreResult = PrivilegedRestoreResult(outcomes: [], cancelled: false)
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    var events: [String] { state.withLock { $0.events } }
    var terminatedProcesses: [RunningAppProcess] { state.withLock { $0.terminatedProcesses } }
    var forceQuit: Bool { state.withLock { $0.forceQuit } }
    var bootoutPlists: [String] { state.withLock { $0.bootoutPlists } }
    var preferenceDomains: [String] { state.withLock { $0.preferenceDomains } }
    var privilegedActions: [PrivilegedAction] { state.withLock { $0.privilegedActions } }
    var restoreActions: [PrivilegedRestoreAction] { state.withLock { $0.restoreActions } }

    func setPrivilegedResult(_ result: PrivilegedExecutionResult) {
        state.withLock { $0.privilegedResult = result }
    }

    func setRestoreResult(_ result: PrivilegedRestoreResult) {
        state.withLock { $0.restoreResult = result }
    }

    func terminateProcesses(
        _ processes: [RunningAppProcess],
        forceAfterTimeout: Bool
    ) async {
        state.withLock {
            $0.events.append("terminate")
            $0.terminatedProcesses = processes
            $0.forceQuit = forceAfterTimeout
        }
    }

    func bootoutUserLaunchAgents(_ plists: [String]) {
        state.withLock {
            $0.events.append("bootout")
            $0.bootoutPlists = plists
        }
    }

    func refreshPreferences(_ domains: [String]) {
        state.withLock {
            $0.events.append("refreshPreferences")
            $0.preferenceDomains = domains
        }
    }

    func executePrivileged(
        actions: [PrivilegedAction],
        home: String
    ) async -> PrivilegedExecutionResult {
        state.withLock {
            $0.events.append("executePrivileged")
            $0.privilegedActions = actions
            return $0.privilegedResult
        }
    }

    func executePrivilegedRestore(
        actions: [PrivilegedRestoreAction],
        home: String
    ) async -> PrivilegedRestoreResult {
        state.withLock {
            $0.events.append("executePrivilegedRestore")
            $0.restoreActions = actions
            return $0.restoreResult
        }
    }
}
