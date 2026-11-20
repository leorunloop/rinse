import AppKit
import SwiftUI

@main
struct RinseApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        WindowGroup("Rinse") {
            RootView()
        }
        .windowResizability(.contentMinSize)
        .defaultSize(width: 1080, height: 780)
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