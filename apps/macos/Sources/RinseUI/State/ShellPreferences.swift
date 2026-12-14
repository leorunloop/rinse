import Foundation
import Observation

/// 菜单栏外壳偏好：菜单栏图标、驻留与首次权限引导的单一事实源。
@MainActor
@Observable
package final class ShellPreferences {
    private enum Key {
        static let showMenuBarIcon = "shell.showMenuBarIcon"
        static let keepRunningInMenuBar = "shell.keepRunningInMenuBar"
        static let hasDismissedFDAGuide = "shell.hasDismissedFDAGuide"
    }

    @ObservationIgnored private let defaults: UserDefaults

    /// 是否在菜单栏显示 Rinse 图标，默认开启。
    package var showMenuBarIcon: Bool {
        didSet {
            defaults.set(showMenuBarIcon, forKey: Key.showMenuBarIcon)
        }
    }

    /// 是否允许关闭主窗口后驻留菜单栏，默认开启。
    package var keepRunningInMenuBar: Bool {
        didSet {
            defaults.set(keepRunningInMenuBar, forKey: Key.keepRunningInMenuBar)
        }
    }

    /// 用户是否已经选择「暂不开启」并关闭首次 FDA 引导。
    package var hasDismissedFDAGuide: Bool {
        didSet {
            defaults.set(hasDismissedFDAGuide, forKey: Key.hasDismissedFDAGuide)
        }
    }

    /// 实际驻留能力：没有菜单栏图标时绝不驻留，防止 app 变成无入口的幽灵进程。
    package var effectiveKeepRunningInMenuBar: Bool {
        showMenuBarIcon && keepRunningInMenuBar
    }

    package init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        showMenuBarIcon = defaults.object(forKey: Key.showMenuBarIcon) as? Bool ?? true
        keepRunningInMenuBar = defaults.object(forKey: Key.keepRunningInMenuBar) as? Bool ?? true
        hasDismissedFDAGuide = defaults.object(forKey: Key.hasDismissedFDAGuide) as? Bool ?? false
    }
}
