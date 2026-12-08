import Foundation

/// 一次性提权执行的结果。
package struct PrivilegedExecutionResult: Sendable, Equatable {
    /// 逐条动作结果。
    package let outcomes: [PrivilegedOutcomeItem]
    /// 用户是否取消了管理员授权。
    package let cancelled: Bool

    /// 创建结果。
    package init(outcomes: [PrivilegedOutcomeItem], cancelled: Bool) {
        self.outcomes = outcomes
        self.cancelled = cancelled
    }
}

/// 一次性提权放回的结果。
package struct PrivilegedRestoreResult: Sendable, Equatable {
    /// 逐条放回结果。
    package let outcomes: [PrivilegedRollbackOutcomeItem]
    /// 用户是否取消了管理员授权。
    package let cancelled: Bool

    /// 创建结果。
    package init(outcomes: [PrivilegedRollbackOutcomeItem], cancelled: Bool) {
        self.outcomes = outcomes
        self.cancelled = cancelled
    }
}

/// 卸载 UI 需要的系统动作边界。
///
/// `RinseUI` 只依赖本协议；真实实现由 `RinseBridge` 注入，测试用纯内存假实现。
package protocol UninstallSystemService: Sendable {
    /// 先优雅退出进程，等待超时后按需强制退出。
    func terminateProcesses(_ processes: [RunningAppProcess], forceAfterTimeout: Bool) async

    /// 对用户级 LaunchAgent 执行 `launchctl bootout`。
    func bootoutUserLaunchAgents(_ plists: [String])

    /// 删除偏好 domain，触发 `cfprefsd` 刷新。
    func refreshPreferences(_ domains: [String])

    /// 在一次管理员授权里执行 Rust 审定过的提权动作。
    func executePrivileged(actions: [PrivilegedAction], home: String) async -> PrivilegedExecutionResult

    /// 在一次管理员授权里放回系统域文件。
    func executePrivilegedRestore(
        actions: [PrivilegedRestoreAction],
        home: String
    ) async -> PrivilegedRestoreResult
}

/// 什么都不做的默认实现：既有 `AppModel(engine: FakeEngine())` 测试无需改动。
package struct NoopUninstallSystemService: UninstallSystemService {
    /// 创建空实现。
    package init() {}

    /// 不退出任何进程。
    package func terminateProcesses(_ processes: [RunningAppProcess], forceAfterTimeout: Bool) async {}

    /// 不执行 bootout。
    package func bootoutUserLaunchAgents(_ plists: [String]) {}

    /// 不刷新偏好。
    package func refreshPreferences(_ domains: [String]) {}

    /// 不执行提权动作。
    package func executePrivileged(
        actions: [PrivilegedAction],
        home: String
    ) async -> PrivilegedExecutionResult {
        PrivilegedExecutionResult(outcomes: [], cancelled: false)
    }

    /// 不执行提权放回。
    package func executePrivilegedRestore(
        actions: [PrivilegedRestoreAction],
        home: String
    ) async -> PrivilegedRestoreResult {
        PrivilegedRestoreResult(outcomes: [], cancelled: false)
    }
}
