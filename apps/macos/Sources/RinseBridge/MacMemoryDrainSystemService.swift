import Darwin
import Foundation
import RinseContract

/// 真实的内存释放系统动作：单 PID 子进程重置与系统缓存软回收。
package struct MacMemoryDrainSystemService: MemoryDrainSystemService {
    package init() {}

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
}
