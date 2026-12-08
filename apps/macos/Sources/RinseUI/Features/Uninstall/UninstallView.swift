import RinseContract
import SwiftUI
import UniformTypeIdentifiers

/// 软件卸载页：顶栏三段胶囊、双模式入口、拖入扫描、Master-Detail 与结果页。
struct UninstallView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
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
                resultTitle: headerTitle,
                isBusy: uninstall.isBusy,
                mode: uninstall.mode,
                isScanning: model.scanPhase == .scanning,
                onBack: { uninstall.dismissExecutionResult() },
                onNavigate: { route in
                    switch route {
                    case .overview: model.openOverview()
                    case .scan: model.openScanResults()
                    case .uninstall: model.openUninstall()
                    }
                },
                onRefresh: {
                    if uninstall.mode == .installedApps {
                        Task { await uninstall.reloadInstalledApps() }
                    } else {
                        Task { await uninstall.orphans.scan() }
                    }
                }
            )
            content
                .pageContentFrame()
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
        .animation(reduceMotion ? nil : Theme.gentleSpring, value: uninstall.executePhase)
    }

    private var isShowingResult: Bool {
        switch uninstall.executePhase {
        case .executing, .rollingBack, .completed, .rolledBack, .failed: true
        case .idle: false
        }
    }

    private var headerTitle: String {
        switch uninstall.executePhase {
        case .executing(.fullUninstall): "正在彻底卸载"
        case .executing(.resetDataOnly): "正在重置数据"
        case .executing(.orphanCleanup): "正在清理残留"
        case .rollingBack: "正在撤销卸载"
        default: "卸载结果"
        }
    }

    @ViewBuilder private var content: some View {
        if isShowingResult {
            resultContent
        } else {
            VStack(spacing: Theme.spacing12) {
                if let dropError = uninstall.dropError {
                    HStack(spacing: Theme.spacing8) {
                        Image(systemName: "info.circle")
                            .font(Theme.fontInlineIcon)
                            .foregroundStyle(Theme.caution)
                        Text(dropError)
                            .font(Theme.fontCaption)
                            .foregroundStyle(Theme.textSecondary)
                        Spacer()
                        Button {
                            uninstall.clearDropError()
                        } label: {
                            Image(systemName: "xmark")
                                .font(Theme.fontInlineIcon)
                                .foregroundStyle(Theme.textTertiary(for: contrast))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("关闭提示")
                    }
                    .padding(Theme.spacing12)
                    .background(
                        Theme.caution.opacity(Theme.tintFillOpacity),
                        in: RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous)
                    )
                }
                modeBar
                if uninstall.mode == .installedApps {
                    installedContent
                } else {
                    OrphanResiduesView(orphans: uninstall.orphans) {
                        isShowingOrphanConfirm = true
                    }
                }
            }
        }
    }

    private var modeBar: some View {
        HStack(spacing: Theme.spacing12) {
            HStack(spacing: 0) {
                modeButton(.installedApps, title: "已安装应用")
                modeButton(.orphans, title: "孤立残留")
            }
            .padding(Theme.segmentedPadding)
            .background(Capsule().fill(Theme.segmentedTrack))
            Spacer()
        }
    }

    private func modeButton(_ mode: UninstallMode, title: String) -> some View {
        Button {
            uninstall.mode = mode
        } label: {
            Text(title)
                .font(Theme.fontCaption)
                .foregroundStyle(uninstall.mode == mode ? Theme.textPrimary : Theme.textSecondary)
                .padding(.horizontal, Theme.spacing12)
                .padding(.vertical, Theme.spacing6)
                .background {
                    if uninstall.mode == mode {
                        Capsule()
                            .fill(Theme.surface)
                            .shadow(
                                color: Theme.cardShadow,
                                radius: Theme.segmentedShadowRadius,
                                x: 0,
                                y: Theme.segmentedShadowY
                            )
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private var installedContent: some View {
        HStack(alignment: .top, spacing: Theme.spacing16) {
            InstalledAppListView(model: uninstall)
            UninstallDetailView(model: uninstall) { intent in
                pendingIntent = intent
                forceQuitProcesses = false
                isShowingConfirm = true
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
        VStack(spacing: Theme.spacing12) {
            ProgressView()
                .controlSize(.regular)
            Text(title)
                .font(Theme.fontTitle)
                .foregroundStyle(Theme.textPrimary)
            Text(detail)
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }

    private func failedResult(_ message: String) -> some View {
        CenteredMessage(title: "操作失败", detail: message) {
            Image(systemName: "exclamationmark.triangle")
                .font(Theme.fontMessageIcon)
                .foregroundStyle(Theme.danger)
                .accessibilityHidden(true)
        } accessory: {
            Button("返回应用列表") { uninstall.dismissExecutionResult() }
                .buttonStyle(PrimaryButtonStyle(isCapsule: true))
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
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            let url: URL? =
                if let data = item as? Data {
                    URL(dataRepresentation: data, relativeTo: nil)
                } else if let url = item as? URL {
                    url
                } else {
                    nil
                }
            guard let url else { return }
            Task { @MainActor in
                await uninstall.scanDroppedApp(url: url)
            }
        }
        return true
    }
}

/// 卸载页统一顶栏：一级态居中胶囊；结果页隐藏胶囊并显示返回。
private struct UninstallHeaderBar: View {
    let uninstall: UninstallModel
    let isFullScreen: Bool
    let isResult: Bool
    let resultTitle: String
    let isBusy: Bool
    let mode: UninstallMode
    let isScanning: Bool
    let onBack: () -> Void
    let onNavigate: (AppRoute) -> Void
    let onRefresh: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isBackHovered = false
    @State private var isRefreshHovered = false

    var body: some View {
        HStack(spacing: Theme.spacing4) {
            if isResult {
                Button(action: onBack) {
                    Image(systemName: "chevron.left")
                        .font(Theme.fontBody)
                        .foregroundStyle(isBackHovered ? Theme.textPrimary : Theme.textSecondary)
                        .frame(width: Theme.spacing28, height: Theme.spacing28)
                        .background(
                            RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous)
                                .fill(isBackHovered ? Theme.surfaceRaised : Color.clear)
                        )
                        .contentShape(
                            RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous)
                        )
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .help(isBusy ? "正在处理，请稍候" : "返回应用列表 (Esc)")
                .accessibilityLabel("返回应用列表")
                .disabled(isBusy)
                .onHover { isBackHovered = $0 }
                Text(resultTitle)
                    .font(Theme.fontAction)
                    .foregroundStyle(Theme.textPrimary)
            } else {
                Text("RINSE")
                    .font(Theme.fontAction)
                    .tracking(Theme.trackingWordmark)
                    .foregroundStyle(Theme.textPrimary)
            }
            Spacer(minLength: Theme.spacing16)
            if !isResult {
                Button(action: onRefresh) {
                    Image(systemName: "arrow.clockwise")
                        .font(Theme.fontCaption)
                        .foregroundStyle(Theme.textSecondary)
                        .frame(width: Theme.spacing28, height: Theme.spacing28)
                        .background(
                            RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous)
                                .fill(isRefreshHovered ? Theme.surfaceRaised : Color.clear)
                        )
                        .contentShape(
                            RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous)
                        )
                }
                .buttonStyle(.plain)
                .help(mode == .installedApps ? "刷新应用列表" : "重新扫描孤立残留")
                .accessibilityLabel(mode == .installedApps ? "刷新应用列表" : "重新扫描孤立残留")
                .disabled(
                    mode == .installedApps
                        ? uninstall.appsPhase == .loading
                        : uninstall.orphans.scanPhase == .scanning
                )
                .onHover { isRefreshHovered = $0 }
                .animation(
                    reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration),
                    value: isRefreshHovered
                )
            }
        }
        .pageHeaderChrome(isFullScreen: isFullScreen)
        .overlay(alignment: .center) {
            if !isResult {
                TopNavPill(selection: .uninstall, isScanning: isScanning, onSelect: onNavigate)
            }
        }
    }
}
