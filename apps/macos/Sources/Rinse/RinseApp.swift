import AppKit
import RinseBridge
import RinseUI
import SwiftUI

/// 程序入口：把真实的 Rust 内核接到界面上。
@main
struct RinseApp: App {
    /// 默认窗口宽度。
    private static let defaultWindowWidth: CGFloat = 1080

    /// 默认窗口高度：让候选表在默认尺寸下至少露出 5 行。
    ///
    /// 小屏上不超过可见高度（`visibleFrame` 已排除菜单栏与 Dock，再留出标题栏的余量）。
    private static var defaultWindowHeight: CGFloat {
        let preferred: CGFloat = 860
        let titleBarAllowance: CGFloat = 60
        guard let screen = NSScreen.main else { return preferred }
        return min(preferred, screen.visibleFrame.height - titleBarAllowance)
    }

    /// 冒烟验证与截图用：设了 `RINSE_AUTOSCAN=1` 时，启动后立即扫描一次。
    private static let isAutoscanRequested = ProcessInfo.processInfo.environment["RINSE_AUTOSCAN"] == "1"

    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel(engine: RustEngine())

    var body: some Scene {
        WindowGroup("Rinse") {
            RootView(model: model)
                .task {
                    if Self.isAutoscanRequested {
                        await model.scan()
                    }
                }
        }
        .windowResizability(.contentMinSize)
        .defaultSize(width: Self.defaultWindowWidth, height: Self.defaultWindowHeight)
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
