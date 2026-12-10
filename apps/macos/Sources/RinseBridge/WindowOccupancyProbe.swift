import AppKit
import CoreGraphics
import RinseContract

/// 零录屏权限的窗口占用探测：只读 PID、层号与可见窗口尺寸，绝不读取窗口标题。
package enum WindowOccupancyProbe {
    /// 最小可见窗口边长：过滤状态栏图标、辅助小窗等噪音。
    private static let minimumWindowSide: CGFloat = 50

    /// 枚举运行中应用及是否拥有标准可见窗口。
    package static func probe() -> [Int32: RunningAppOccupancy] {
        let hasWindow = visibleWindowPIDs()
        var result: [Int32: RunningAppOccupancy] = [:]
        for app in NSWorkspace.shared.runningApplications {
            let pid = app.processIdentifier
            result[pid] = RunningAppOccupancy(
                pid: pid,
                bundleID: app.bundleIdentifier,
                isRegularApp: app.activationPolicy == .regular,
                isActiveFrontmost: app.isActive,
                isHidden: app.isHidden,
                hasVisibleWindow: hasWindow.contains(pid)
            )
        }
        return result
    }

    /// 收集拥有标准可见窗口的 PID。
    ///
    /// 只读取 `kCGWindowOwnerPID`、`kCGWindowLayer` 与 `kCGWindowBounds`；
    /// `kCGWindowName` 会触发录屏权限，本函数刻意不碰。
    private static func visibleWindowPIDs() -> Set<Int32> {
        guard
            let windows = CGWindowListCopyWindowInfo(
                [.optionOnScreenOnly, .excludeDesktopElements],
                kCGNullWindowID
            ) as? [[String: Any]]
        else {
            return []
        }
        var pids: Set<Int32> = []
        for window in windows {
            guard let layer = window[kCGWindowLayer as String] as? Int, layer == 0 else {
                continue
            }
            guard let pidNumber = window[kCGWindowOwnerPID as String] as? NSNumber else {
                continue
            }
            let pid = pidNumber.int32Value
            guard
                let boundsDictionary = window[kCGWindowBounds as String] as? NSDictionary,
                let bounds = CGRect(
                    dictionaryRepresentation: boundsDictionary as CFDictionary
                )
            else {
                continue
            }
            guard bounds.width >= minimumWindowSide, bounds.height >= minimumWindowSide else {
                continue
            }
            pids.insert(pid)
        }
        return pids
    }
}
