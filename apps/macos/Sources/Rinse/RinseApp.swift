import AppKit
import RinseAI
import RinseBridge
import RinseUI
import SwiftUI

/// 程序入口：把真实的 Rust 内核接到界面上。
@main
struct RinseApp: App {
    /// 默认窗口宽度：引用 `RootView.defaultWindowSize` 单一事实源。
    private static var defaultWindowWidth: CGFloat {
        RootView.defaultWindowSize.width
    }

    /// 默认窗口高度：与四段分区严丝合缝，小屏上不超过可见高度。
    private static var defaultWindowHeight: CGFloat {
        let preferred = RootView.defaultWindowSize.height
        let titleBarAllowance: CGFloat = 60
        guard let screen = NSScreen.main else { return preferred }
        return min(preferred, screen.visibleFrame.height - titleBarAllowance)
    }

    /// 冒烟验证与截图用：设了 `RINSE_AUTOSCAN=1` 时，启动后立即扫描一次。
    private static let isAutoscanRequested = ProcessInfo.processInfo.environment["RINSE_AUTOSCAN"] == "1"
    /// 主窗口与设置窗共用的内核入口。
    private static let sharedEngine = RustEngine()

    @Environment(\.openWindow) private var openWindow
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel(
        engine: RinseApp.sharedEngine,
        uninstallSystem: MacUninstallSystemService(),
        memoryDrainSystem: MacMemoryDrainSystemService(),
        scheduleAgent: MacLaunchAgentManager(),
        advisor: AdvisorViewModel(
            gateway: RemoteAdvisorGateway(),
            configStore: FileAdvisorConfigStore(),
            credentialStore: KeychainCredentialStore()
        )
    )

    var body: some Scene {
        @Bindable var preferences = model.shellPreferences

        Window("Rinse", id: "main") {
            MainWindowHost(
                model: model,
                delegate: delegate,
                isAutoscanRequested: Self.isAutoscanRequested
            )
        }
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unified(showsTitle: false))
        .windowResizability(.automatic)
        .defaultSize(width: Self.defaultWindowWidth, height: Self.defaultWindowHeight)
        .defaultPosition(.center)

        .commands {
            CommandGroup(after: .appInfo) {
                Button("检查更新…") {
                    checkForUpdatesFromMenu()
                }
            }
            // 单窗口工具，不需要「新建」。
            CommandGroup(replacing: .newItem) {}
            CommandMenu("操作") {
                let isRouteSwitchLocked = model.uninstall.isBusy || model.memoryDrain.isBusy

                Button("概览") { model.openOverview() }
                    .keyboardShortcut("1", modifiers: [.command])
                    .disabled(isRouteSwitchLocked)

                Button("清理") { model.openScanResults() }
                    .keyboardShortcut("2", modifiers: [.command])
                    .disabled(isRouteSwitchLocked)

                Button("卸载") { model.openUninstall() }
                    .keyboardShortcut("3", modifiers: [.command])
                    .disabled(isRouteSwitchLocked)

                Button("空间") { model.openSpace() }
                    .keyboardShortcut("4", modifiers: [.command])
                    .disabled(isRouteSwitchLocked)

                Button("顾问") { model.openAdvisor() }
                    .keyboardShortcut("5", modifiers: [.command])
                    .disabled(isRouteSwitchLocked)

                Divider()

                Button("开始扫描") {
                    Task { await model.startOrOpenScan() }
                }
                .keyboardShortcut("r", modifiers: [.command])
                .disabled(
                    model.engineIncompatibilityMessage != nil
                        || (model.route == .scan && model.scanPhase == .scanning)
                )

                Button("刷新系统读数") {
                    Task { await model.refreshStatus() }
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(model.engineIncompatibilityMessage != nil)

                Divider()

                Toggle(
                    "扫描完成提示音",
                    isOn: Binding(
                        get: { model.config.soundEnabled },
                        set: { next in
                            Task { await model.setSoundEnabled(next) }
                        }
                    )
                )
            }
        }

        MenuBarExtra(isInserted: $preferences.showMenuBarIcon) {
            MenuBarPopoverHost(model: model, delegate: delegate)
        } label: {
            MenuBarLabel(hasPendingPlan: model.actionablePendingPlan != nil)
        }
        .menuBarExtraStyle(.window)

        Settings {
            RinseSettingsHost(model: model)
        }
    }

    private func checkForUpdatesFromMenu() {
        let hasVisibleMainWindow = NSApp.windows.contains { window in
            window.title == "Rinse" && !(window is NSPanel) && window.isVisible
        }
        if hasVisibleMainWindow {
            NSApp.activate(ignoringOtherApps: true)
            model.updater.presentAndCheck()
            return
        }
        ShellWindowActivation.activateMainWindow(using: openWindow)
        Task { @MainActor in
            await Task.yield()
            model.updater.presentAndCheck()
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// 由主窗口宿主接线，实时读取 `effectiveKeepRunningInMenuBar`。
    var shouldKeepRunningInMenuBar: () -> Bool = { false }
    /// 由宿主提供，通过 SwiftUI 的 `openWindow` 唤回主窗口。
    var activateMainWindow: () -> Void = {}

    func applicationWillFinishLaunching(_ notification: Notification) {
        // 在 SwiftUI 创建 WindowGroup 之前清除历史窗口位置/平铺缓存，防止继承放大或平铺后的尺寸。
        clearSavedWindowFrames()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        clearSavedWindowFrames()
        for window in NSApp.windows {
            window.setFrameAutosaveName("")
            window.isRestorable = false
            window.collectionBehavior.insert(.fullScreenPrimary)
        }

        // 从 Finder / open 启动时确保是前台普通应用（而不是菜单栏代理）。
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(windowWillClose(_:)),
            name: NSWindow.willCloseNotification,
            object: nil
        )
    }

    private func clearSavedWindowFrames() {
        let defaults = UserDefaults.standard
        defaults.set(false, forKey: "NSQuitAlwaysKeepsWindows")
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix("NSWindow Frame ") {
            defaults.removeObject(forKey: key)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !shouldKeepRunningInMenuBar()
    }

    func applicationShouldHandleReopen(
        _ sender: NSApplication,
        hasVisibleWindows flag: Bool
    ) -> Bool {
        sender.setActivationPolicy(.regular)
        activateMainWindow()
        sender.activate(ignoringOtherApps: true)
        return true
    }

    @objc
    private func windowWillClose(_ notification: Notification) {
        Task { @MainActor [weak self] in
            await Task.yield()
            self?.hideDockIfOnlyMenuBarRemains()
        }
    }

    private func hideDockIfOnlyMenuBarRemains() {
        guard shouldKeepRunningInMenuBar() else { return }
        let hasVisibleRegularWindow = NSApp.windows.contains { window in
            !(window is NSPanel)
                && window.styleMask.contains(.titled)
                && window.isVisible
        }
        if !hasVisibleRegularWindow {
            NSApp.setActivationPolicy(.accessory)
        }
    }
}
