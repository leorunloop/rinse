import AppKit

/// 扫描完成时的轻量系统提示音（「叮」仪式感）：走原生系统音效，不阻塞主线程。
@MainActor
package enum CompletionChime {
    /// 持久化用户开关的 `UserDefaults` 键名。
    package static let preferenceKey = "rinse.completionChimeEnabled"

    private static let soundName = NSSound.Name("Glass")

    /// 是否开启扫描完成提示音；首次未配置时默认开启。
    package static var isEnabled: Bool {
        get {
            guard UserDefaults.standard.object(forKey: preferenceKey) != nil else {
                return true
            }
            return UserDefaults.standard.bool(forKey: preferenceKey)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: preferenceKey)
        }
    }

    /// 仅在开启时播放一声清脆短提示音。
    package static func playIfEnabled() {
        guard isEnabled else { return }
        NSSound(named: soundName)?.play()
    }
}
