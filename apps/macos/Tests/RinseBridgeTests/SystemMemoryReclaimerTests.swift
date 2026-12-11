import Darwin
import Testing

@testable import RinseBridge

/// 系统缓存软回收的脚本契约与授权错误映射。
@Suite struct SystemMemoryReclaimerTests {
    @Test func scriptContainsOnlyTheFixedThreeStepPipeline() {
        let script = SystemMemoryReclaimer.reclaimScript
        #expect(script.contains("/bin/sync"))
        #expect(script.contains("/usr/bin/memory_pressure -S -l warn"))
        #expect(script.contains("sleep 1.5"))
        #expect(script.contains("kill -INT"))
        #expect(script.contains("/usr/sbin/purge"))
    }

    @Test func scriptRunsSyncThenPressureThenPurge() {
        let script = SystemMemoryReclaimer.reclaimScript
        guard let sync = script.range(of: "/bin/sync"),
            let pressure = script.range(of: "/usr/bin/memory_pressure -S -l warn"),
            let purge = script.range(of: "/usr/sbin/purge")
        else {
            Issue.record("固定三步脚本缺少步骤")
            return
        }
        #expect(sync.lowerBound < pressure.lowerBound)
        #expect(pressure.lowerBound < purge.lowerBound)
    }

    @Test func userCancellationMapsToCancelled() {
        #expect(
            SystemMemoryReclaimer.mapAppleScriptError(
                errorNumber: -128,
                message: "用户取消"
            ) == .cancelled
        )
    }

    @Test func otherAuthorizationErrorsMapToFailure() {
        let status = SystemMemoryReclaimer.mapAppleScriptError(
            errorNumber: 1,
            message: "管理员授权执行失败"
        )
        #expect(status == .failed("管理员授权执行失败"))
    }

    @Test func resetSubprocessRejectsZeroNegativeAndCurrentProcess() async {
        let service = MacMemoryDrainSystemService()
        for pid in [0, -1, Darwin.getpid()] {
            let status = await service.resetSubprocess(pid: pid)
            guard case .failed(_) = status else {
                Issue.record("PID \(pid) 不应被接受，实际：\(status)")
                continue
            }
        }
    }
}
