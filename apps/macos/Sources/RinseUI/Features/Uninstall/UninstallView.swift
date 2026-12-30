import RinseContract
import SwiftUI
import UniformTypeIdentifiers

/// 应用页：主视图为纯粹双栏，软件更新/孤立残留从左卡底栏 Push 进入，与卸载结果共用导航栈。
struct UninstallView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let model: AppModel
    let isFullScreen: Bool

    @State private var isShowingConfirm = false
    @State private var isShowingOrphanConfirm = false
    @State private var pendingIntent: UninstallIntent = .fullUninstall
    @State private var forceQuitProcesses = false
    @State private var isDropTargeted = false
    private static let dropDash: [CGFloat] = [6, 4]

    private var uninstall: UninstallModel { model.uninstall }

    var body: some View {
        VStack(spacing: 0) {
            UninstallHeaderBar(
                uninstall: uninstall,
                isFullScreen: isFullScreen,
                isResult: isShowingResult,
                isPushed: isPushed,
                resultTitle: headerTitle,
                isBusy: uninstall.isBusy,
                mode: uninstall.mode,
                onBack: handleBack,
                onRefresh: refreshCurrentMode
            )
            NavigationPushStage(isPushed: isPushed) {
                browseContent
                    .pageContentFrame()
            } detail: {
                pushedContent
                    .pageContentFrame()
            }
        }
        .background(Theme.background)
        .overlay(dropOverlay)
        .onDrop(of: [UTType.fileURL], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers)
        }
        .task {
            if uninstall.appsPhase == .idle {
                await uninstall.loadInstalledApps()
            }
        }
        .sheet(isPresented: $isShowingConfirm) {
            if let plan = uninstall.plan {
                UninstallConfirmSheet(
                    model: uninstall,
                    plan: plan,
                    intent: pendingIntent,
                    isPresented: $isShowingConfirm,
                    forceQuitProcesses: $forceQuitProcesses
                ) {
                    let intent = pendingIntent
                    let force = forceQuitProcesses
                    Task { await uninstall.executeUninstall(intent: intent, forceQuitProcesses: force) }
                }
            }
        }
        .sheet(isPresented: $isShowingOrphanConfirm) {
            OrphanConfirmSheet(orphans: uninstall.orphans, isPresented: $isShowingOrphanConfirm) {
                Task { await uninstall.executeOrphanCleanup() }
            }
        }
    }

    private var isShowingResult: Bool {
        switch uninstall.executePhase {
        case .executing, .rollingBack, .completed, .rolledBack, .failed: true
        case .idle: false
        }
    }

    private var isPushed: Bool {
        isShowingResult || uninstall.mode != .installedApps
    }

    private var headerTitle: String {
        if isShowingResult {
            switch uninstall.executePhase {
            case .executing(.fullUninstall): return "正在彻底卸载"
            case .executing(.resetDataOnly): return "正在重置数据"
            case .executing(.orphanCleanup): return "正在清理残留"
            case .rollingBack: return "正在撤销卸载"
            default: return "卸载结果"
            }
        }
        return "应用"
    }

    private func handleBack() {
        if isShowingResult {
            uninstall.dismissExecutionResult()
        } else {
            uninstall.mode = .installedApps
        }
    }

    private var browseContent: some View {
        VStack(spacing: Theme.spacing8) {
            if let dropError = uninstall.dropError {
                NoticeBox(tone: .caution, icon: "info.circle", detail: dropError, showsBorder: false) {
                    Button {
                        uninstall.clearDropError()
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .buttonStyle(IconButtonStyle())
                    .accessibilityLabel("关闭提示")
                }
            }
            HStack(alignment: .top, spacing: Theme.cardGap) {
                InstalledAppListView(model: uninstall)
                UninstallDetailView(
                    model: uninstall,
                    onRequestIntent: { intent in
                        pendingIntent = intent
                        forceQuitProcesses = false
                        isShowingConfirm = true
                    },
                    onOpenFullDiskAccess: { model.openFullDiskAccessSettings() }
                )
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder private var pushedContent: some View {
        if isShowingResult {
            resultContent
        } else {
            switch uninstall.mode {
            case .updates:
                SoftwareUpdateView(
                    softwareUpdates: uninstall.softwareUpdates,
                    installedApps: uninstall.installedApps
                )
            case .orphans:
                OrphanResiduesView(orphans: uninstall.orphans) {
                    isShowingOrphanConfirm = true
                }
            case .installedApps:
                EmptyView()
            }
        }
    }

    private func refreshCurrentMode() {
        switch uninstall.mode {
        case .installedApps:
            Task { await uninstall.reloadInstalledApps() }
        case .updates:
            Task { await uninstall.softwareUpdates.checkForUpdates(apps: uninstall.installedApps) }
        case .orphans:
            Task { await uninstall.orphans.scan() }
        }
    }

    @ViewBuilder private var resultContent: some View {
        switch uninstall.executePhase {
        case .executing(let intent):
            switch intent {
            case .fullUninstall:
                progressState(
                    title: "正在彻底卸载…",
                    detail: "正在退出运行中进程并将文件移入废纸篓；如弹出管理员授权请确认。"
                )
            case .resetDataOnly:
                progressState(
                    title: "正在重置应用数据…",
                    detail: "正在保留应用本体并清理关联数据；如弹出管理员授权请确认。"
                )
            case .orphanCleanup:
                progressState(
                    title: "正在清理孤立残留…",
                    detail: "正在将选中的孤立残留移入废纸篓；如弹出管理员授权请确认。"
                )
            }
        case .rollingBack:
            progressState(
                title: "正在撤销本次卸载…",
                detail: "正在按日志逆序放回原路径；如含系统域条目将弹出一次管理员授权。"
            )
        case .completed:
            if let report = uninstall.lastResultReport {
                resultPage(report)
            } else {
                failedResult("执行结果不可用，请返回应用列表重试。")
            }
        case .rolledBack:
            if let report = uninstall.lastResultReport, let rollback = uninstall.lastRollbackReport {
                resultPage(report, rollback: rollback)
            } else {
                failedResult("回滚结果不可用，请返回应用列表重试。")
            }
        case .failed(let message):
            failedResult(message)
        default:
            EmptyView()
        }
    }

    private func resultPage(
        _ report: UninstallApplyReport,
        rollback: UninstallRollbackReport? = nil
    ) -> some View {
        UninstallResultPage(
            report: report,
            rollback: rollback,
            isBusy: uninstall.isBusy,
            onRollback: { Task { await uninstall.rollbackLastUninstall() } },
            onBack: { uninstall.dismissExecutionResult() }
        )
    }

    private func progressState(title: String, detail: String) -> some View {
        CenteredLoadingState(title: title, detail: detail, controlSize: .regular)
    }

    private func failedResult(_ message: String) -> some View {
        CenteredMessage(title: "操作失败", detail: message) {
            Image(systemName: "exclamationmark.triangle")
                .font(Theme.fontMessageIcon)
                .foregroundStyle(Theme.danger)
                .accessibilityHidden(true)
        } accessory: {
            Button("返回应用列表") { uninstall.dismissExecutionResult() }
                .buttonStyle(PrimaryButtonStyle())
        }
    }

    @ViewBuilder private var dropOverlay: some View {
        if isDropTargeted {
            ZStack {
                Theme.accent.opacity(Theme.tintFillOpacity)
                RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous)
                    .strokeBorder(
                        Theme.accent,
                        style: StrokeStyle(
                            lineWidth: Theme.hairlineWidth,
                            dash: Self.dropDash
                        )
                    )
                Text("松手扫描该应用及其全部关联文件")
                    .font(Theme.fontTitle)
                    .foregroundStyle(Theme.accent)
            }
            .padding(Theme.spacing16)
            .allowsHitTesting(false)
        }
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first else { return false }
        _ = provider.loadObject(ofClass: NSURL.self) { item, _ in
            guard let url = item as? URL else { return }
            Task { @MainActor in
                await uninstall.scanDroppedApp(url: url)
            }
        }
        return true
    }
}

/// 应用页统一顶栏：主态居中胶囊；推入态（软件更新 / 孤立残留 / 结果页）左上显示 `< 应用` 或结果标题。
private struct UninstallHeaderBar: View {
    let uninstall: UninstallModel
    let isFullScreen: Bool
    let isResult: Bool
    let isPushed: Bool
    let resultTitle: String
    let isBusy: Bool
    let mode: UninstallMode
    let onBack: () -> Void
    let onRefresh: () -> Void

    private var refreshLabel: String {
        switch mode {
        case .installedApps: "刷新应用列表"
        case .updates: "检查更新"
        case .orphans: "重新扫描孤立残留"
        }
    }

    private var isRefreshDisabled: Bool {
        switch mode {
        case .installedApps: uninstall.appsPhase == .loading
        case .updates: uninstall.softwareUpdates.isChecking
        case .orphans: uninstall.orphans.scanPhase == .scanning
        }
    }

    var body: some View {
        HStack(spacing: Theme.spacing4) {
            if isPushed {
                ChromeBackButton(title: resultTitle, action: onBack)
                    .help(isBusy ? "正在处理，请稍候" : "返回应用列表 (Esc)")
                    .accessibilityLabel("返回应用列表")
                    .disabled(isBusy)
            } else {
                BrandWordmark()
            }
            Spacer(minLength: Theme.spacing16)
            if !isResult {
                Button(action: onRefresh) {
                    Image(systemName: "arrow.clockwise")
                        .font(Theme.fontCaption)
                }
                .buttonStyle(ChromeGhostIconButtonStyle())
                .help(refreshLabel)
                .accessibilityLabel(refreshLabel)
                .disabled(isRefreshDisabled)
            }
        }
        .pageHeaderChrome(isFullScreen: isFullScreen)
    }
}
