import AppKit
import SwiftUI

/// 实时读数的开与停：把窗口可见性与系统睡眠、唤醒转给模型，并在该刷新的期间驱动每秒一次的采样。
///
/// 什么时候算「该刷新」由 ``AppModel/isLive`` 决定，这里只负责转达事件与起停任务。
struct LiveUpdateLifecycle: ViewModifier {
    let model: AppModel

    func body(content: Content) -> some View {
        let workspace = NSWorkspace.shared.notificationCenter
        content
            .onAppear {
                model.startLiveUpdates(isWindowVisible: Self.hasVisibleWindow)
            }
            .onReceive(
                NotificationCenter.default.publisher(for: NSWindow.didChangeOcclusionStateNotification)
            ) { _ in
                model.setWindowVisible(Self.hasVisibleWindow)
            }
            .onReceive(
                NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)
            ) { _ in
                model.setWindowVisible(Self.hasVisibleWindow)
            }
            .onReceive(
                NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)
            ) { notification in
                let closingWindow = notification.object as? NSWindow
                if Self.isMainWindow(closingWindow) {
                    model.setWindowVisible(false)
                } else {
                    Task { @MainActor in
                        await Task.yield()
                        model.setWindowVisible(Self.hasVisibleWindow)
                    }
                }
            }
            .onReceive(workspace.publisher(for: NSWorkspace.willSleepNotification)) { _ in
                model.systemWillSleep()
            }
            .onReceive(workspace.publisher(for: NSWorkspace.didWakeNotification)) { _ in
                model.systemDidWake()
            }
            // `isLive` 一变，上一个任务被取消、按新值重新起一个：为真时一直采样，为假时立刻结束。
            .task(id: model.isLive) {
                guard model.isLive else { return }
                await model.runLiveSampling()
            }
    }

    /// 主窗口是否真实可见且未被遮挡。
    ///
    /// 只认标题为 `Rinse` 的常规窗口：设置窗、菜单栏面板与弹出说明都不是主窗口。
    /// 主窗口关闭后必须立即为 `false`，否则菜单栏常驻时 1 Hz 采样会在后台空转。
    private static var hasVisibleWindow: Bool {
        NSApp.windows.contains { window in
            isMainWindow(window)
                && window.isVisible
                && window.occlusionState.contains(.visible)
        }
    }

    private static func isMainWindow(_ window: NSWindow?) -> Bool {
        guard let window else { return false }
        return !(window is NSPanel)
            && window.title == "Rinse"
            && window.styleMask.contains(.titled)
    }
}
