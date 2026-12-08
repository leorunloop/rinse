import AppKit
import Foundation
import RinseContract

/// 把 Rust 审定过的白名单动作合并成一次管理员授权执行。
///
/// 所有路径都经过 POSIX 单引号转义；脚本只由固定模板与转义后的参数组成，
/// 外部输入不可能变成新的 shell 语法。
package enum PrivilegedExecutor {
    /// 一次提权卸载执行的结果。
    package struct Execution: Sendable {
        /// 逐条结果。
        package let outcomes: [PrivilegedOutcomeItem]
        /// 是否为用户取消授权。
        package let cancelled: Bool

        /// 创建结果。
        package init(outcomes: [PrivilegedOutcomeItem], cancelled: Bool) {
            self.outcomes = outcomes
            self.cancelled = cancelled
        }
    }

    /// 一次提权放回执行的结果。
    package struct RestoreExecution: Sendable {
        /// 逐条放回结果。
        package let outcomes: [PrivilegedRollbackOutcomeItem]
        /// 是否为用户取消授权。
        package let cancelled: Bool

        /// 创建结果。
        package init(outcomes: [PrivilegedRollbackOutcomeItem], cancelled: Bool) {
            self.outcomes = outcomes
            self.cancelled = cancelled
        }
    }

    /// 严格 POSIX 单引号转义。
    package static func shellSingleQuoted(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// 生成一次提权卸载脚本。`home` 是当前用户 home，系统文件会移入其 `.Trash`。
    package static func buildPrivilegedScript(
        actions: [PrivilegedAction],
        home: String,
        uid: uid_t,
        gid: gid_t
    ) -> String {
        let trashRoot = home + "/.Trash"
        var parts: [String] = [
            "set +e",
            "mkdir -p \(shellSingleQuoted(trashRoot))",
        ]
        for (index, action) in actions.enumerated() {
            parts.append(actionScript(action, trashRoot: trashRoot, index: index, uid: uid, gid: gid))
        }
        return parts.joined(separator: "; ")
    }

    /// 生成一次管理员放回脚本；只用于 `pendingPrivilegedRestore`。
    ///
    /// 系统域路径（`/Library/...`、`/private/...`）放回后恢复 `0:0`（`root:wheel`）属主，
    /// 避免破坏 `launchd` 对 LaunchDaemons / PrivilegedHelperTools 的权限要求。
    package static func buildRestoreScript(
        actions: [PrivilegedRestoreAction],
        home: String,
        uid: uid_t,
        gid: gid_t
    ) -> String {
        _ = home
        var parts: [String] = ["set +e"]
        for action in actions {
            let trashed = shellSingleQuoted(action.trashedPath)
            let original = shellSingleQuoted(action.originalPath)
            let parent = shellSingleQuoted((action.originalPath as NSString).deletingLastPathComponent)
            let itemID = shellSingleQuoted(action.itemID)
            let owner = isSystemOwnedPath(action.originalPath) ? "0:0" : "\(uid):\(gid)"
            parts.append(
                "if [ -e \(trashed) ] && [ ! -e \(original) ]; then "
                    + "mkdir -p \(parent) && mv -n \(trashed) \(original) && chown \(owner) \(original) "
                    + "&& printf 'OK|%s|%s\\n' \(itemID) \(original) "
                    + "|| printf 'ERR|%s|restore failed\\n' \(itemID); "
                    + "else printf 'SKIP|%s|original exists or trash missing\\n' \(itemID); fi"
            )
        }
        return parts.joined(separator: "; ")
    }

    /// 解析卸载脚本输出为逐条结果；缺少输出的动作按失败处理。
    package static func parseOutcomes(
        _ output: String,
        actions: [PrivilegedAction]
    ) -> [PrivilegedOutcomeItem] {
        var parsed: [String: (ApplyStatus, String)] = [:]
        for line in output.split(separator: "\n") {
            let fields = line.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false)
            guard fields.count == 3 else { continue }
            let id = String(fields[1])
            let detail = String(fields[2])
            switch fields[0] {
            case "OK": parsed[id] = (.trashed, detail)
            case "SKIP": parsed[id] = (.skipped, detail)
            case "ERR": parsed[id] = (.failed, detail)
            default: break
            }
        }

        return actions.map { action in
            let id = identity(of: action)
            let path = originalPath(of: action)
            guard let (status, detail) = parsed[id] else {
                return PrivilegedOutcomeItem(
                    itemID: id,
                    path: path,
                    status: .failed,
                    reason: "提权动作没有返回结果"
                )
            }
            return PrivilegedOutcomeItem(
                itemID: id,
                path: path,
                status: status,
                trashedPath: status == .trashed ? detail : nil,
                reason: status == .trashed ? nil : detail
            )
        }
    }

    /// 解析管理员放回脚本输出为逐条结果；缺少输出的动作按失败处理。
    package static func parseRestoreOutcomes(
        _ output: String,
        actions: [PrivilegedRestoreAction]
    ) -> [PrivilegedRollbackOutcomeItem] {
        var parsed: [String: (RollbackStatus, String)] = [:]
        for line in output.split(separator: "\n") {
            let fields = line.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false)
            guard fields.count == 3 else { continue }
            let id = String(fields[1])
            let detail = String(fields[2])
            switch fields[0] {
            case "OK": parsed[id] = (.restored, detail)
            case "SKIP": parsed[id] = (.skipped, detail)
            case "ERR": parsed[id] = (.failed, detail)
            default: break
            }
        }

        return actions.map { action in
            guard let (status, detail) = parsed[action.itemID] else {
                return PrivilegedRollbackOutcomeItem(
                    itemID: action.itemID,
                    path: action.originalPath,
                    trashedPath: action.trashedPath,
                    status: .failed,
                    reason: "提权放回没有返回结果"
                )
            }
            return PrivilegedRollbackOutcomeItem(
                itemID: action.itemID,
                path: action.originalPath,
                trashedPath: action.trashedPath,
                status: status,
                reason: status == .restored ? nil : detail
            )
        }
    }

    /// 执行一次批量提权卸载；最多弹一次 Touch ID / 管理员密码框。
    package static func execute(
        actions: [PrivilegedAction],
        home: String,
        uid: uid_t = getuid(),
        gid: gid_t = getgid()
    ) async -> Execution {
        guard !actions.isEmpty else {
            return Execution(outcomes: [], cancelled: false)
        }
        let script = buildPrivilegedScript(actions: actions, home: home, uid: uid, gid: gid)
        return await runAppleScript(script: script) { result in
            switch result {
            case .success(let output):
                return Execution(outcomes: parseOutcomes(output, actions: actions), cancelled: false)
            case .failure(let failure):
                return failureExecution(
                    errorNumber: failure.errorNumber,
                    message: failure.message,
                    actions: actions
                )
            }
        }
    }

    /// 执行一次批量提权放回；最多弹一次 Touch ID / 管理员密码框。
    package static func executeRestore(
        actions: [PrivilegedRestoreAction],
        home: String,
        uid: uid_t = getuid(),
        gid: gid_t = getgid()
    ) async -> RestoreExecution {
        guard !actions.isEmpty else {
            return RestoreExecution(outcomes: [], cancelled: false)
        }
        let script = buildRestoreScript(actions: actions, home: home, uid: uid, gid: gid)
        return await runAppleScript(script: script) { result in
            switch result {
            case .success(let output):
                return RestoreExecution(
                    outcomes: parseRestoreOutcomes(output, actions: actions),
                    cancelled: false
                )
            case .failure(let failure):
                return restoreFailureExecution(
                    errorNumber: failure.errorNumber,
                    message: failure.message,
                    actions: actions
                )
            }
        }
    }

    /// 把 AppleScript 错误映射成逐条卸载结果：-128 是用户取消，诚实标记为 skipped。
    package static func failureExecution(
        errorNumber: Int,
        message: String,
        actions: [PrivilegedAction]
    ) -> Execution {
        let cancelled = errorNumber == -128
        let reason = cancelled ? "用户取消了管理员授权" : message
        return Execution(
            outcomes: actions.map {
                PrivilegedOutcomeItem(
                    itemID: identity(of: $0),
                    path: originalPath(of: $0),
                    status: cancelled ? .skipped : .failed,
                    reason: reason
                )
            },
            cancelled: cancelled
        )
    }

    /// 把 AppleScript 错误映射成逐条放回结果：-128 是用户取消，诚实标记为 skipped。
    package static func restoreFailureExecution(
        errorNumber: Int,
        message: String,
        actions: [PrivilegedRestoreAction]
    ) -> RestoreExecution {
        let cancelled = errorNumber == -128
        let reason = cancelled ? "用户取消了管理员授权" : message
        return RestoreExecution(
            outcomes: actions.map {
                PrivilegedRollbackOutcomeItem(
                    itemID: $0.itemID,
                    path: $0.originalPath,
                    trashedPath: $0.trashedPath,
                    status: cancelled ? .skipped : .failed,
                    reason: reason
                )
            },
            cancelled: cancelled
        )
    }

    private struct AppleScriptFailure: Error {
        let errorNumber: Int
        let message: String
    }

    private static func runAppleScript<Value: Sendable>(
        script: String,
        transform: @escaping @Sendable (Result<String, AppleScriptFailure>) -> Value
    ) async -> Value {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let escaped =
                    script
                    .replacingOccurrences(of: "\\", with: "\\\\")
                    .replacingOccurrences(of: "\"", with: "\\\"")
                    .replacingOccurrences(of: "\n", with: "\" & linefeed & \"")
                let source = "do shell script \"\(escaped)\" with administrator privileges"
                var error: NSDictionary?
                let result = NSAppleScript(source: source)?.executeAndReturnError(&error)
                if let error {
                    let number = error[NSAppleScript.errorNumber] as? Int ?? 0
                    let failure = AppleScriptFailure(
                        errorNumber: number,
                        message: "管理员授权执行失败：\(error)"
                    )
                    continuation.resume(returning: transform(.failure(failure)))
                    return
                }
                continuation.resume(returning: transform(.success(result?.stringValue ?? "")))
            }
        }
    }

    private static func actionScript(
        _ action: PrivilegedAction,
        trashRoot: String,
        index: Int,
        uid: uid_t,
        gid: gid_t
    ) -> String {
        switch action {
        case .bootoutAndTrashSystemPlist(let itemID, let path, _):
            return trashCommand(
                itemID: itemID,
                path: path,
                trashRoot: trashRoot,
                index: index,
                uid: uid,
                gid: gid,
                bootout: true
            )
        case .trashSystemPath(let itemID, let path, _):
            return trashCommand(
                itemID: itemID,
                path: path,
                trashRoot: trashRoot,
                index: index,
                uid: uid,
                gid: gid,
                bootout: false
            )
        case .forgetPkgReceipt(let itemID, let pkgID, let plistPath):
            let quotedID = shellSingleQuoted(itemID)
            let pkg = shellSingleQuoted(pkgID)
            let plist = shellSingleQuoted(plistPath)
            return "if /usr/sbin/pkgutil --forget \(pkg) >/dev/null 2>&1; "
                + "then printf 'OK|%s|%s\\n' \(quotedID) \(plist); "
                + "else printf 'ERR|%s|pkgutil forget failed\\n' \(quotedID); fi"
        case .unknown:
            return "printf 'ERR|unknown|不支持的提权动作\\n'"
        }
    }

    private static func trashCommand(
        itemID: String,
        path: String,
        trashRoot: String,
        index: Int,
        uid: uid_t,
        gid: gid_t,
        bootout: Bool
    ) -> String {
        let name = (path as NSString).lastPathComponent
        let safeName = name.isEmpty ? "item-\(index)" : name
        let baseTarget = trashRoot + "/" + safeName
        let quotedPath = shellSingleQuoted(path)
        let quotedBase = shellSingleQuoted(baseTarget)
        let quotedID = shellSingleQuoted(itemID)
        // 系统级 LaunchAgent 挂在 gui/<uid> 域，LaunchDaemon 挂在 system 域，双域兼容 bootout。
        let boot =
            bootout
            ? "/bin/launchctl bootout gui/\(uid) \(quotedPath) >/dev/null 2>&1; "
                + "/bin/launchctl bootout system \(quotedPath) >/dev/null 2>&1; "
            : ""
        let findUnique =
            "target=\(quotedBase); n=1; "
            + "while [ -e \"$target\" ]; do target=\(quotedBase)\".$n\"; n=$((n+1)); done; "
        return findUnique + boot
            + "if mv -n \(quotedPath) \"$target\"; then "
            + "chown \(uid):\(gid) \"$target\" >/dev/null 2>&1; "
            + "printf 'OK|%s|%s\\n' \(quotedID) \"$target\"; "
            + "else printf 'ERR|%s|mv failed\\n' \(quotedID); fi"
    }

    private static func isSystemOwnedPath(_ path: String) -> Bool {
        path.hasPrefix("/Library/") || path.hasPrefix("/private/")
    }

    private static func identity(of action: PrivilegedAction) -> String {
        switch action {
        case .bootoutAndTrashSystemPlist(let itemID, _, _),
            .trashSystemPath(let itemID, _, _),
            .forgetPkgReceipt(let itemID, _, _):
            return itemID
        case .unknown:
            return "unknown"
        }
    }

    private static func originalPath(of action: PrivilegedAction) -> String {
        switch action {
        case .bootoutAndTrashSystemPlist(_, let path, _),
            .trashSystemPath(_, let path, _):
            return path
        case .forgetPkgReceipt(_, _, let plistPath):
            return plistPath
        case .unknown:
            return ""
        }
    }
}
