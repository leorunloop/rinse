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

    /// 还有没有看得见的主窗口。
    ///
    /// 只看带标题栏的窗口：弹出的说明、悬停提示各自也是窗口，它们的出现与消失不该影响刷新。
    /// 一个带标题栏的窗口都还没有（界面刚出现）时按可见算，之后由可见性通知纠正。
    private static var hasVisibleWindow: Bool {
        let titledWindows = NSApp.windows.filter { $0.styleMask.contains(.titled) }
        return titledWindows.isEmpty
            || titledWindows.contains { $0.isVisible && $0.occlusionState.contains(.visible) }
    }
}
