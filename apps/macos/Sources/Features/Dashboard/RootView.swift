import AppKit
import SwiftUI

/// 主窗口：顶栏、指标区、控制条、结果区自上而下排开。
struct RootView: View {
    @StateObject private var model = AppModel()

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spacing24) {
            HeaderBar(model: model)
            HStack(alignment: .top, spacing: Theme.spacing16) {
                ReclaimableCard(plan: model.plan)
                    .frame(maxWidth: .infinity, alignment: .leading)
                ReadoutsPanel(model: model)
                    .frame(width: 320)
            }
            ControlBar(model: model)
            ResultsPanel(model: model)
        }
        .padding(Theme.spacing32)
        .frame(minWidth: 960, minHeight: 680)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.background)
        .preferredColorScheme(.dark)
        .onAppear {
            model.startLiveUpdates()
            // 冒烟测试与截图用：RINSE_AUTOSCAN=1 时启动即扫描一次。
            if ProcessInfo.processInfo.environment["RINSE_AUTOSCAN"] == "1" {
                model.scan()
            }
        }
        .modifier(LiveUpdateLifecycle(model: model))
    }
}

/// 把窗口可见性与系统睡眠/唤醒转给模型；暂停与恢复的规则在 `AppModel` 里。
private struct LiveUpdateLifecycle: ViewModifier {
    let model: AppModel

    func body(content: Content) -> some View {
        let workspace = NSWorkspace.shared.notificationCenter
        content
            .onReceive(
                NotificationCenter.default.publisher(for: NSWindow.didChangeOcclusionStateNotification)
            ) { note in
                guard let window = note.object as? NSWindow else { return }
                model.setWindowVisible(window.occlusionState.contains(.visible))
            }
            .onReceive(workspace.publisher(for: NSWorkspace.willSleepNotification)) { _ in
                model.suspendLiveUpdates()
            }
            .onReceive(workspace.publisher(for: NSWorkspace.didWakeNotification)) { _ in
                model.resumeLiveUpdates()
            }
    }
}
