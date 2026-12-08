import RinseContract

/// `UninstallSystemService` 的 macOS 实现：只做转发，安全判断全在 Rust 或 `PrivilegedExecutor`。
package struct MacUninstallSystemService: UninstallSystemService {
    /// 创建服务。
    package init() {}

    /// 优雅退出应用进程，超时后按需强制退出。
    package func terminateProcesses(
        _ processes: [RunningAppProcess],
        forceAfterTimeout: Bool
    ) async {
        await UninstallRuntimeHelper.terminate(
            processes: processes,
            forceAfterTimeout: forceAfterTimeout
        )
    }

    /// 用户级 LaunchAgent 先 bootout。
    package func bootoutUserLaunchAgents(_ plists: [String]) {
        UninstallRuntimeHelper.bootoutUserLaunchAgents(plists)
    }

    /// 偏好 plist 已移走后刷新 cfprefsd。
    package func refreshPreferences(_ domains: [String]) {
        UninstallRuntimeHelper.refreshPreferences(domains)
    }

    /// 一次管理员授权执行全部系统域动作。
    package func executePrivileged(
        actions: [PrivilegedAction],
        home: String
    ) async -> PrivilegedExecutionResult {
        let execution = await PrivilegedExecutor.execute(actions: actions, home: home)
        return PrivilegedExecutionResult(
            outcomes: execution.outcomes,
            cancelled: execution.cancelled
        )
    }

    /// 一次管理员授权放回全部系统域文件。
    package func executePrivilegedRestore(
        actions: [PrivilegedRestoreAction],
        home: String
    ) async -> PrivilegedRestoreResult {
        let execution = await PrivilegedExecutor.executeRestore(actions: actions, home: home)
        return PrivilegedRestoreResult(
            outcomes: execution.outcomes,
            cancelled: execution.cancelled
        )
    }
}
