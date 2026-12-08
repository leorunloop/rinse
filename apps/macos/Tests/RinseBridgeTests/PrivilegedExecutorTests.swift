import RinseContract
import Testing

@testable import RinseBridge

/// 提权脚本的纯函数边界：转义、模板生成、输出解析、放回脚本与取消授权映射。
@Suite struct PrivilegedExecutorTests {
    private let actions: [PrivilegedAction] = [
        .trashSystemPath(itemID: "a", path: "/Library/Foo", bytes: 7),
        .bootoutAndTrashSystemPlist(
            itemID: "b",
            path: "/Library/LaunchDaemons/com.example.plist",
            bytes: 1
        ),
        .forgetPkgReceipt(
            itemID: "c",
            pkgID: "com.example.pkg",
            plistPath: "/private/var/db/receipts/com.example.pkg.plist"
        ),
    ]

    @Test func shellQuotingHandlesQuotesSpacesAndMetacharacters() {
        #expect(PrivilegedExecutor.shellSingleQuoted("plain") == "'plain'")
        #expect(PrivilegedExecutor.shellSingleQuoted("a b") == "'a b'")
        #expect(PrivilegedExecutor.shellSingleQuoted("it's") == "'it'\\''s'")
        #expect(PrivilegedExecutor.shellSingleQuoted("$(rm -rf /)") == "'$(rm -rf /)'")
        #expect(PrivilegedExecutor.shellSingleQuoted("`whoami`") == "'`whoami`'")
        #expect(PrivilegedExecutor.shellSingleQuoted("line\nbreak") == "'line\nbreak'")
    }

    @Test func scriptUsesCollisionLoopNoClobberAndDualDomainBootout() {
        let script = PrivilegedExecutor.buildPrivilegedScript(
            actions: actions,
            home: "/Users/alice; rm -rf /",
            uid: 501,
            gid: 20
        )
        #expect(script.contains("mkdir -p '/Users/alice; rm -rf /" + "/.Trash'"))
        #expect(script.contains("while [ -e \"$target\" ]"))
        #expect(script.contains("mv -n '/Library/Foo' \"$target\""))
        #expect(script.contains("/bin/launchctl bootout gui/501 '/Library/LaunchDaemons/com.example.plist'"))
        #expect(script.contains("/bin/launchctl bootout system '/Library/LaunchDaemons/com.example.plist'"))
        #expect(script.contains("/usr/sbin/pkgutil --forget 'com.example.pkg'"))
        #expect(script.contains("printf 'OK|%s|%s\\n' 'c' '/private/var/db/receipts/com.example.pkg.plist'"))
        #expect(!script.contains("rm -rf /;"))
    }

    @Test func maliciousPathCannotBreakOutOfSingleQuotes() {
        let script = PrivilegedExecutor.buildPrivilegedScript(
            actions: [
                .trashSystemPath(itemID: "x", path: "/tmp/a'; touch /tmp/pwned; echo '", bytes: 1)
            ],
            home: "/Users/alice",
            uid: 501,
            gid: 20
        )
        #expect(script.contains("'/tmp/a'\\''; touch /tmp/pwned; echo '\\'''"))
        #expect(!script.contains("; touch /tmp/pwned; echo ';"))
    }

    @Test func restoreScriptCreatesParentAndRestoresRootOwnershipForSystemPaths() {
        let restoreActions = [
            PrivilegedRestoreAction(
                itemID: "d",
                trashedPath: "/Users/alice/.Trash/com.example.plist",
                originalPath: "/Library/LaunchDaemons/com.example.plist"
            ),
            PrivilegedRestoreAction(
                itemID: "e",
                trashedPath: "/Users/alice/.Trash/Demo.app",
                originalPath: "/Applications/Demo.app"
            ),
        ]
        let script = PrivilegedExecutor.buildRestoreScript(
            actions: restoreActions,
            home: "/Users/alice",
            uid: 501,
            gid: 20
        )
        let expectedMove =
            "mv -n '/Users/alice/.Trash/com.example.plist' "
            + "'/Library/LaunchDaemons/com.example.plist'"
        #expect(script.contains("mkdir -p '/Library/LaunchDaemons'"))
        #expect(script.contains(expectedMove))
        #expect(script.contains("chown 0:0 '/Library/LaunchDaemons/com.example.plist'"))
        #expect(script.contains("chown 501:20 '/Applications/Demo.app'"))
    }

    @Test func outcomesParseOKERRAndMissingResults() {
        let output = """
            OK|a|/Users/alice/.Trash/Foo
            ERR|b|mv failed
            """
        let outcomes = PrivilegedExecutor.parseOutcomes(output, actions: actions)
        #expect(outcomes.count == 3)
        #expect(outcomes[0].status == .trashed)
        #expect(outcomes[0].trashedPath == "/Users/alice/.Trash/Foo")
        #expect(outcomes[1].status == .failed)
        #expect(outcomes[1].reason == "mv failed")
        #expect(outcomes[2].status == .failed)
        #expect(outcomes[2].reason == "提权动作没有返回结果")
    }

    @Test func restoreOutcomesParseOKSkipAndCancel() {
        let restoreActions = [
            PrivilegedRestoreAction(
                itemID: "d",
                trashedPath: "/Users/alice/.Trash/a.plist",
                originalPath: "/Library/LaunchDaemons/a.plist"
            ),
            PrivilegedRestoreAction(
                itemID: "e",
                trashedPath: "/Users/alice/.Trash/b.plist",
                originalPath: "/Library/LaunchDaemons/b.plist"
            ),
        ]
        let output = """
            OK|d|/Library/LaunchDaemons/a.plist
            SKIP|e|original exists or trash missing
            """
        let parsed = PrivilegedExecutor.parseRestoreOutcomes(output, actions: restoreActions)
        #expect(parsed[0].status == .restored)
        #expect(parsed[1].status == .skipped)

        let cancelled = PrivilegedExecutor.restoreFailureExecution(
            errorNumber: -128,
            message: "ignored",
            actions: restoreActions
        )
        #expect(cancelled.cancelled)
        #expect(cancelled.outcomes.allSatisfy { $0.status == .skipped })
    }

    @Test func cancelMapsEveryActionToSkipped() {
        let execution = PrivilegedExecutor.failureExecution(
            errorNumber: -128,
            message: "ignored",
            actions: actions
        )
        #expect(execution.cancelled)
        #expect(execution.outcomes.count == 3)
        #expect(execution.outcomes.allSatisfy { $0.status == .skipped })
        #expect(execution.outcomes.allSatisfy { $0.reason == "用户取消了管理员授权" })
    }

    @Test func otherAppleScriptErrorsAreReportedAsFailures() {
        let execution = PrivilegedExecutor.failureExecution(
            errorNumber: -600,
            message: "application isn't running",
            actions: [actions[0]]
        )
        #expect(!execution.cancelled)
        #expect(execution.outcomes[0].status == .failed)
        #expect(execution.outcomes[0].reason == "application isn't running")
    }
}
