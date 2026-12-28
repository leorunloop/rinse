import AppKit
import SwiftUI

/// 主窗口：挂载统一 A 纸全景首页，收紧紧凑窗口尺寸，并维持系统读数的实时生命周期。
package struct RootView: View {
    /// 全局统一默认窗口尺寸（供 `RinseApp` 默认场景与窗口校准共同遵循）。
    package static let defaultWindowSize = CGSize(width: 960, height: 644)
    private static let minimumSize = CGSize(width: 880, height: 600)

    private let model: AppModel
    @State private var isFullScreen = false
    @State private var isShowingCleanResult = false

    package init(model: AppModel) {
        self.model = model
    }

    package var body: some View {
        ZStack {
            switch model.route {
            case .overview:
                OverviewView(model: model, isFullScreen: isFullScreen)
            case .scan:
                ScanView(
                    model: model,
                    isFullScreen: isFullScreen,
                    isShowingCleanResult: $isShowingCleanResult,
                    onOpenAdvisorProviders: {
                        model.openAdvisor()
                        model.advisor.openProvidersManager()
                    },
                    onContinueInAdvisor: { query in
                        model.openAdvisor()
                        model.advisor.startNewConversation()
                        model.advisor.startDiagnosis(query: query, model: model)
                    }
                )
            case .uninstall:
                UninstallView(model: model, isFullScreen: isFullScreen)
            case .space:
                SpaceView(
                    space: model.space,
                    advisor: model.advisor,
                    disk: model.disk,
                    isFullScreen: isFullScreen,
                    isFullDiskAccess: model.fullDiskAccess == .granted,
                    excludedPaths: model.config.excludedPaths,
                    installedAppNames: model.uninstall.installedApps.map(\.name),
                    homePath: model.status?.home ?? NSHomeDirectory(),
                    onOpenFDAGuide: { model.presentFDAGuide() },
                    onOpenAdvisorProviders: {
                        model.openAdvisor()
                        model.advisor.openProvidersManager()
                    },
                    onExcludePath: { await model.excludePath($0) }
                )
            case .advisor:
                AdvisorView(
                    model: model,
                    advisor: model.advisor,
                    isFullScreen: isFullScreen
                )
            }
        }
        .overlay(alignment: .top) {
            TopNavPill(
                selection: model.route,
                isScanning: model.scanPhase == .scanning,
                isSpaceScanning: model.isSpaceScanning,
                isVisible: showsTopNavPill,
                onSelect: navigate
            )
            .frame(height: Theme.chromeBarHeight)
            .allowsHitTesting(showsTopNavPill)
        }
        .ignoresSafeArea(.container, edges: .top)
        .toolbar {
            toolbarAnchor
        }
        .toolbarBackground(.hidden, for: .windowToolbar)
        .frame(
            minWidth: Self.minimumSize.width,
            idealWidth: Self.defaultWindowSize.width,
            maxWidth: .infinity,
            minHeight: Self.minimumSize.height,
            idealHeight: Self.defaultWindowSize.height,
            maxHeight: .infinity
        )
        .background(Theme.background)
        .background(
            WindowFrameGuard(targetSize: Self.defaultWindowSize) { fullScreen in
                if isFullScreen != fullScreen {
                    isFullScreen = fullScreen
                }
            }
        )
        .tint(Theme.accent)
        .environment(model.updater)
        .floatingToast(
            updateToastItem,
            placement: showsTopNavPill ? .belowChrome : .topChrome,
            onAction: { model.updater.presentSheet() },
            onDismiss: { model.updater.dismissUpdateToast() }
        )
        .modifier(LiveUpdateLifecycle(model: model))
        .sheet(
            isPresented: Binding(
                get: { model.isShowingFDAGuide },
                set: { isPresented in
                    if !isPresented, model.isShowingFDAGuide {
                        model.dismissFDAGuide(remember: model.fullDiskAccess != .granted)
                    }
                }
            )
        ) {
            FullDiskAccessGuideView(model: model)
        }
        .onChange(of: model.route) { _, newRoute in
            if newRoute != .scan {
                isShowingCleanResult = false
            }
        }
        .onChange(of: model.scanPhase) { oldPhase, newPhase in
            if oldPhase == .scanning, newPhase == .done {
                CompletionChime.playIfEnabled()
            }
        }
    }

    private var updateToastItem: FloatingToastItem? {
        guard let release = model.updater.pendingToastRelease else { return nil }
        return FloatingToastItem(
            id: "app-update-\(release.tagName)",
            tone: .success,
            message: "发现新版本 \(release.latestVersion)",
            actionLabel: "查看更新",
            autoDismissSeconds: Theme.toastSuccessDurationSeconds
        )
    }

    private var isShowingUninstallResult: Bool {
        switch model.uninstall.executePhase {
        case .executing, .rollingBack, .completed, .rolledBack, .failed: true
        case .idle: false
        }
    }

    private var showsTopNavPill: Bool {
        switch model.route {
        case .overview:
            !model.isShowingMemoryDrain
        case .scan:
            !isShowingCleanResult
        case .uninstall:
            !isShowingUninstallResult
        case .space:
            SpaceHeaderBar.showsTopNav(in: model.space.phase)
        case .advisor:
            AdvisorHeaderBar.showsTopNav(isManagingProviders: model.advisor.isManagingProviders)
        }
    }

    private func navigate(to route: AppRoute) {
        switch route {
        case .overview: model.openOverview()
        case .scan: model.openScanResults()
        case .uninstall: model.openUninstall()
        case .space: model.openSpace()
        case .advisor: model.openAdvisor()
        }
    }

    // 保留一个隐形工具栏锚点，让 SwiftUI 真正保留 52pt 统一标题栏间距（交通灯内缩 19pt），同时隐藏系统玻璃底托。
    @ToolbarContentBuilder private var toolbarAnchor: some ToolbarContent {
        if #available(macOS 26.0, *) {
            ToolbarItem(placement: .navigation) {
                Color.clear
                    .frame(width: 1, height: 1)
                    .accessibilityHidden(true)
            }
            .sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: .navigation) {
                Color.clear
                    .frame(width: 1, height: 1)
                    .accessibilityHidden(true)
            }
        }
    }
}

/// 在窗口首次挂载时配置透明统一标题栏、监听当前窗口全屏状态并居中对齐目标尺寸。
private struct WindowFrameGuard: NSViewRepresentable {
    let targetSize: CGSize
    let onFullScreenChange: (Bool) -> Void

    func makeNSView(context: Context) -> GuardView {
        GuardView(targetSize: targetSize, onFullScreenChange: onFullScreenChange)
    }

    func updateNSView(_ nsView: GuardView, context: Context) {}

    final class GuardView: NSView {
        private let targetSize: CGSize
        private let onFullScreenChange: (Bool) -> Void
        private var hasCalibrated = false

        init(targetSize: CGSize, onFullScreenChange: @escaping (Bool) -> Void) {
            self.targetSize = targetSize
            self.onFullScreenChange = onFullScreenChange
            super.init(frame: .zero)
        }

        deinit {
            NotificationCenter.default.removeObserver(self)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }

            configureUnifiedTitlebar(window)
            observeFullScreen(window)
            reportFullScreenState(for: window)

            guard !hasCalibrated else { return }
            let autosaveName = window.frameAutosaveName
            if !autosaveName.isEmpty {
                NSWindow.removeFrame(usingName: autosaveName)
                window.setFrameAutosaveName("")
            }
            window.isRestorable = false
            window.collectionBehavior.insert(.fullScreenPrimary)
            calibrate(window)

            NotificationCenter.default.removeObserver(
                self,
                name: NSWindow.didBecomeKeyNotification,
                object: nil
            )
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(windowDidBecomeKey(_:)),
                name: NSWindow.didBecomeKeyNotification,
                object: window
            )
        }

        @objc
        private func windowDidBecomeKey(_ notification: Notification) {
            guard let window = notification.object as? NSWindow else { return }
            configureUnifiedTitlebar(window)
            reportFullScreenState(for: window)

            guard !hasCalibrated else { return }
            hasCalibrated = true
            NotificationCenter.default.removeObserver(
                self,
                name: NSWindow.didBecomeKeyNotification,
                object: window
            )
            calibrate(window)
            Task { @MainActor [weak self, weak window] in
                guard let self, let window else { return }
                self.configureUnifiedTitlebar(window)
                self.calibrate(window)
                self.reportFullScreenState(for: window)
            }
        }

        @objc
        private func windowFullScreenWillEnter(_ notification: Notification) {
            updateFullScreenState(true)
        }

        @objc
        private func windowFullScreenDidEnter(_ notification: Notification) {
            updateFullScreenState(true)
        }

        @objc
        private func windowFullScreenDidExit(_ notification: Notification) {
            updateFullScreenState(false)
        }

        private func observeFullScreen(_ window: NSWindow) {
            NotificationCenter.default.removeObserver(
                self,
                name: NSWindow.willEnterFullScreenNotification,
                object: nil
            )
            NotificationCenter.default.removeObserver(
                self,
                name: NSWindow.didEnterFullScreenNotification,
                object: nil
            )
            NotificationCenter.default.removeObserver(
                self,
                name: NSWindow.didExitFullScreenNotification,
                object: nil
            )
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(windowFullScreenWillEnter(_:)),
                name: NSWindow.willEnterFullScreenNotification,
                object: window
            )
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(windowFullScreenDidEnter(_:)),
                name: NSWindow.didEnterFullScreenNotification,
                object: window
            )
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(windowFullScreenDidExit(_:)),
                name: NSWindow.didExitFullScreenNotification,
                object: window
            )
        }

        private func reportFullScreenState(for window: NSWindow) {
            updateFullScreenState(window.styleMask.contains(.fullScreen))
        }

        private func updateFullScreenState(_ fullScreen: Bool) {
            Task { @MainActor [onFullScreenChange] in
                onFullScreenChange(fullScreen)
            }
        }

        private func configureUnifiedTitlebar(_ window: NSWindow) {
            window.styleMask.insert(.fullSizeContentView)
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.isMovableByWindowBackground = true
        }

        private func calibrate(_ window: NSWindow) {
            guard !window.styleMask.contains(.fullScreen) else { return }
            let screen = NSScreen.main ?? window.screen
            let size = Self.clampedSize(targetSize, for: screen)
            window.setContentSize(size)
            if let screen {
                let frameSize = window.frame.size
                let visible = screen.visibleFrame
                let origin = CGPoint(
                    x: visible.midX - frameSize.width / 2,
                    y: visible.midY - frameSize.height / 2
                )
                window.setFrameOrigin(origin)
            } else {
                window.center()
            }
        }

        private static func clampedSize(_ preferred: CGSize, for screen: NSScreen?) -> CGSize {
            guard let visible = screen?.visibleFrame else { return preferred }
            let allowance: CGFloat = 60
            return CGSize(
                width: min(preferred.width, visible.width - allowance),
                height: min(preferred.height, visible.height - allowance)
            )
        }
    }
}
