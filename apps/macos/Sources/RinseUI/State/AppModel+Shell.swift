import AppKit
import Observation

/// FDA 引导所需的系统跳转能力；注入后可在单测与后续维护中替换。
@MainActor
package protocol FDAGuideSystemOpening {
    /// 打开系统设置中的「完全磁盘访问权限」页面。
    func openFullDiskAccessSettings()
    /// 在 Finder 中定位当前 Rinse.app。
    func revealRinseInFinder()
}

/// 默认实现：只负责系统设置深链与 Finder 定位，不发起任何权限变更。
@MainActor
package struct SystemFDAGuideOpener: FDAGuideSystemOpening {
    package init() {}

    package func openFullDiskAccessSettings() {
        guard
            let url = URL(
                string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"
            )
        else { return }
        NSWorkspace.shared.open(url)
    }

    package func revealRinseInFinder() {
        FinderActions.reveal(url: Bundle.main.bundleURL)
    }
}

/// AppModel 持有的轻量 FDA 状态容器，避免主文件继续膨胀。
@MainActor
@Observable
package final class AppShellState {
    package var isShowingFDAGuide = false
    @ObservationIgnored package let system: any FDAGuideSystemOpening
    /// 同一进程只允许启动时自动弹一次，用户临时关闭后不反复打扰。
    @ObservationIgnored package var hasAutoPresentedFDAGuide = false
    /// 本次进程是否已完成主窗口冷启动初始化。
    @ObservationIgnored package var hasCompletedInitialLaunch = false

    package init(system: any FDAGuideSystemOpening) {
        self.system = system
    }
}

extension AppModel {
    /// 当前是否展示 FDA 权限引导页。
    package var isShowingFDAGuide: Bool {
        get { shellState.isShowingFDAGuide }
        set { shellState.isShowingFDAGuide = newValue }
    }

    /// 主动打开 FDA 引导页（空间页、菜单栏与设置窗共用）。
    package func presentFDAGuide() {
        shellState.isShowingFDAGuide = true
    }

    /// 关闭 FDA 引导页；`remember` 为真时记录用户不再自动弹出。
    package func dismissFDAGuide(remember: Bool) {
        shellState.isShowingFDAGuide = false
        if remember {
            shellPreferences.hasDismissedFDAGuide = true
        }
    }

    /// 启动后仅对未授权、未忽略且非冒烟自动扫描的会话弹出一次。
    package func maybePresentInitialFDAGuide(isAutoscanRequested: Bool) {
        guard !shellState.hasAutoPresentedFDAGuide,
            !isAutoscanRequested,
            fullDiskAccess == .denied,
            !shellPreferences.hasDismissedFDAGuide
        else { return }
        shellState.hasAutoPresentedFDAGuide = true
        shellState.isShowingFDAGuide = true
    }

    /// 引导页显示期间应用重新激活时，只做一次只读状态刷新。
    package func refreshStatusForFDAGuideIfNeeded() async {
        guard shellState.isShowingFDAGuide else { return }
        await refreshStatus()
    }

    /// 主窗口冷启动初始化：配置加载、首次 FDA 引导与可选自动扫描全进程只执行一次。
    package func performInitialLaunchIfNeeded(isAutoscanRequested: Bool) async {
        guard !shellState.hasCompletedInitialLaunch else { return }
        shellState.hasCompletedInitialLaunch = true
        await loadConfig()
        maybePresentInitialFDAGuide(isAutoscanRequested: isAutoscanRequested)
        if isAutoscanRequested {
            await scan()
        } else {
            updater.scheduleAutomaticCheck()
        }
    }

    /// 在系统设置中打开完全磁盘访问页面。
    package func openFullDiskAccessSettings() {
        shellState.system.openFullDiskAccessSettings()
    }

    /// 在 Finder 中显示正在运行的 Rinse.app。
    package func revealRinseInFinder() {
        shellState.system.revealRinseInFinder()
    }

    /// 在概览页内打开「释放内存」整页子视图。
    package func openMemoryDrain() {
        openOverview()
        setMemoryDrainPresentation(true)
    }

    /// 关闭「释放内存」子视图，回到概览仪表台。
    package func closeMemoryDrain() {
        setMemoryDrainPresentation(false)
    }
}
