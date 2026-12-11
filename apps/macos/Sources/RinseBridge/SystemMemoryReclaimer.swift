import Foundation
import RinseContract

/// 固定三步系统缓存软回收：sync → memory_pressure 广播 → purge。
///
/// 脚本完全硬编码，不接收任何外部路径或参数；只在用户显式勾选时执行一次，
/// 由系统管理员授权框完成提权。
package enum SystemMemoryReclaimer {
    /// 软回收脚本：先落盘脏页，再用 1.5 秒温和压力通知促使应用释放可丢弃缓存。
    package static let reclaimScript = #"""
        set -e
        /bin/sync
        /usr/bin/memory_pressure -S -l warn >/dev/null 2>&1 &
        mp_pid=$!
        sleep 1.5
        kill -INT "$mp_pid" 2>/dev/null || true
        wait "$mp_pid" 2>/dev/null || true
        /usr/sbin/purge
        """#

    /// 执行一次固定的管理员授权回收。
    package static func execute() async -> SystemCacheReclaimStatus {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let escaped =
                    reclaimScript
                    .replacingOccurrences(of: "\\", with: "\\\\")
                    .replacingOccurrences(of: "\"", with: "\\\"")
                    .replacingOccurrences(of: "\n", with: "\" & linefeed & \"")
                let source = "do shell script \"\(escaped)\" with administrator privileges"
                var error: NSDictionary?
                guard let script = NSAppleScript(source: source) else {
                    continuation.resume(returning: .failed("无法初始化管理员授权脚本"))
                    return
                }
                _ = script.executeAndReturnError(&error)
                if let error {
                    let number = error[NSAppleScript.errorNumber] as? Int ?? 0
                    let detail =
                        (error[NSAppleScript.errorBriefMessage] as? String)
                        ?? (error[NSAppleScript.errorMessage] as? String)
                        ?? "错误码 \(number)"
                    continuation.resume(
                        returning: mapAppleScriptError(
                            errorNumber: number,
                            message: detail
                        )
                    )
                    return
                }
                continuation.resume(returning: .succeeded)
            }
        }
    }

    /// 把 AppleScript 错误映射为可展示状态。
    package static func mapAppleScriptError(
        errorNumber: Int,
        message: String
    ) -> SystemCacheReclaimStatus {
        errorNumber == -128 ? .cancelled : .failed(message)
    }
}
