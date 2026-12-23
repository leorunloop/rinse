import AppKit
import RinseUI
import SwiftUI

/// 主窗口宿主：接线外壳偏好，并在启动后完成配置加载与首次 FDA 引导。
struct MainWindowHost: View {
    let model: AppModel
    let delegate: AppDelegate
    let isAutoscanRequested: Bool

    @Environment(\.openWindow) private var openWindow

    var body: some View {
        @Bindable var updater = model.updater

        RootView(model: model)
            .sheet(isPresented: $updater.isPresentingSheet) {
                AppUpdateSheet(updater: updater)
            }
            .onAppear {
                configure()
            }
            .task {
                configure()
                await model.performInitialLaunchIfNeeded(
                    isAutoscanRequested: isAutoscanRequested
                )
            }
    }

    private func configure() {
        delegate.shouldKeepRunningInMenuBar = { [model] in
            model.shellPreferences.effectiveKeepRunningInMenuBar
        }
        delegate.activateMainWindow = {
            ShellWindowActivation.activateMainWindow(using: openWindow)
        }
    }
}

/// 菜单栏弹窗宿主：把 SwiftUI 的窗口与设置动作接到系统级回调。
struct MenuBarPopoverHost: View {
    let model: AppModel
    let delegate: AppDelegate

    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        MenuBarPopoverView(
            model: model,
            onActivateMainWindow: {
                ShellWindowActivation.activateMainWindow(using: openWindow)
            },
            onOpenSettings: {
                ShellWindowActivation.openSettings(using: openSettings)
            },
            onQuit: {
                NSApp.terminate(nil)
            }
        )
        .onAppear {
            delegate.shouldKeepRunningInMenuBar = { [model] in
                model.shellPreferences.effectiveKeepRunningInMenuBar
            }
            delegate.activateMainWindow = {
                ShellWindowActivation.activateMainWindow(using: openWindow)
            }
        }
    }
}

/// 设置窗宿主：设置页里的权限引导入口也能把已关闭的主窗口唤回。
struct RinseSettingsHost: View {
    let model: AppModel

    @Environment(\.openWindow) private var openWindow

    var body: some View {
        RinseSettingsView(
            engine: model.engine,
            scheduleAgent: model.scheduleAgent,
            onSaved: { saved in
                await model.adoptSavedConfig(saved)
                await model.refreshScheduleAgentState()
            },
            onPendingPlanChanged: { snapshot in
                model.pendingPlan = snapshot
            },
            shellPreferences: model.shellPreferences,
            fullDiskAccess: model.fullDiskAccess ?? .unknown,
            onOpenFDAGuide: {
                ShellWindowActivation.activateMainWindow(using: openWindow)
                Task { @MainActor in
                    await Task.yield()
                    model.presentFDAGuide()
                }
            },
            updater: model.updater,
            onOpenUpdateSheet: {
                ShellWindowActivation.activateMainWindow(using: openWindow)
                Task { @MainActor in
                    await Task.yield()
                    model.updater.presentSheet()
                }
            },
            advisor: model.advisor,
            onOpenAdvisorProviders: {
                ShellWindowActivation.activateMainWindow(using: openWindow)
                Task { @MainActor in
                    await Task.yield()
                    model.openAdvisor()
                    model.advisor.openProvidersManager()
                }
            }
        )
    }
}

/// 统一的窗口唤回动作：先恢复 Dock 图标，再打开或前置主窗口。
@MainActor
enum ShellWindowActivation {
    static func activateMainWindow(using openWindow: OpenWindowAction) {
        NSApp.setActivationPolicy(.regular)
        openWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
        Task { @MainActor in
            await Task.yield()
            if let main = NSApp.windows.first(where: { $0.title == "Rinse" && !($0 is NSPanel) }) {
                main.makeKeyAndOrderFront(nil)
            }
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    static func openSettings(using openSettings: OpenSettingsAction) {
        NSApp.setActivationPolicy(.regular)
        openSettings()
        NSApp.activate(ignoringOtherApps: true)
    }
}
