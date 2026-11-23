import AppKit
import SwiftUI

@main
struct RinseApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    /// 默认窗口高度：让候选表在默认尺寸下至少露出 5 行。
    ///
    /// 小屏上不超过可见高度（`visibleFrame` 已排除菜单栏与 Dock，再留出标题栏的余量）。
    private static var defaultWindowHeight: CGFloat {
        let preferred: CGFloat = 860
        let titleBarAllowance: CGFloat = 60
        guard let screen = NSScreen.main else { return preferred }
        return min(preferred, screen.visibleFrame.height - titleBarAllowance)
    }

    var body: some Scene {
        WindowGroup("Rinse") {
            RootView()
        }
        .windowResizability(.contentMinSize)
        .defaultSize(width: 1080, height: Self.defaultWindowHeight)
        .commands {
            // 单窗口工具，不需要「新建」。
            CommandGroup(replacing: .newItem) {}
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // 从 Finder / open 启动时确保是前台普通应用（而不是菜单栏代理）。
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}
