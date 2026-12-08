import RinseContract
import SwiftUI

/// 独立扫描页主容器：52pt 统一顶栏 + 单页多态（扫描动效 / 整窗结果 / 失败或空态）。
///
/// 性能隔离：本视图及子视图不读取 `model.cpu`、`model.network`、`model.diskIo`、
/// `model.topCpuProcesses` 等 1 Hz 采样字段，避免后台采样引发扫描页每秒重绘。
struct ScanView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObserveInjection private var inject
    @State private var isViewingPreviousResults = false
    /// 清理结果页是否在场：顶栏标题与唯一的返回入口都跟着它切换。
    @State private var isShowingCleanResult = false

    let model: AppModel
    let isFullScreen: Bool

    var body: some View {
        VStack(spacing: 0) {
            ScanHeaderBar(
                scanPhase: model.scanPhase,
                scanStartedAt: model.scanStartedAt,
                lastScan: model.lastScan,
                isViewingPreviousResults: isViewingPreviousResults,
                isShowingCleanResult: isShowingCleanResult,
                isFullScreen: isFullScreen,
                onNavigate: { route in
                    switch route {
                    case .overview: model.openOverview()
                    case .scan: model.openScanResults()
                    case .uninstall: model.openUninstall()
                    }
                },
                onBack: {
                    if isShowingCleanResult {
                        isShowingCleanResult = false
                    } else {
                        model.openOverview()
                    }
                }
            )

            stageBody
                .pageContentFrame()
        }
        .background(Theme.background)
        .onChange(of: model.scanPhase) { _, newPhase in
            if newPhase == .scanning || newPhase == .done {
                isViewingPreviousResults = false
            }
            if newPhase == .scanning {
                isShowingCleanResult = false
            }
        }
        .onChange(of: model.route) { _, newRoute in
            if newRoute == .overview {
                isViewingPreviousResults = false
                isShowingCleanResult = false
            }
        }
        .enableInjection()
    }

    @ViewBuilder private var stageBody: some View {
        let transition: AnyTransition =
            reduceMotion
            ? .identity
            : .opacity.combined(with: .offset(y: ScanStageMetrics.revealOffsetY))

        ZStack {
            switch model.scanPhase {
            case .scanning:
                ScanProgressView(startedAt: model.scanStartedAt ?? Date())
                    .transition(transition)

            case .done:
                if let scan = model.lastScan {
                    resultsView(for: scan, isStale: false)
                        .transition(transition)
                } else {
                    idleFallbackView
                        .transition(transition)
                }

            case .failed(let message):
                if isViewingPreviousResults, let scan = model.lastScan {
                    resultsView(for: scan, isStale: true)
                        .transition(transition)
                } else {
                    ScanFailedView(
                        message: message,
                        hasPreviousResult: model.lastScan != nil,
                        canRetry: model.engineIncompatibilityMessage == nil,
                        onRetry: { Task { await model.scan() } },
                        onBack: { model.openOverview() },
                        onViewPrevious: { isViewingPreviousResults = true }
                    )
                    .transition(transition)
                }

            case .idle:
                if let scan = model.lastScan {
                    resultsView(for: scan, isStale: false)
                        .transition(transition)
                } else {
                    idleFallbackView
                        .transition(transition)
                }
            }
        }
        .animation(reduceMotion ? nil : Theme.gentleSpring, value: model.scanPhase)
    }

    private func resultsView(for scan: CompletedScan, isStale: Bool) -> some View {
        ScanResultsView(
            scan: scan,
            isShowingStaleFromFailure: isStale,
            cleanedFindingIDs: model.cleanedFindingIDs,
            cleanPhase: model.cleanPhase,
            lastBatch: model.lastBatch,
            showsResultPage: $isShowingCleanResult,
            onRescan: { Task { await model.scan() } },
            onApply: { scopeLabel, items in
                Task { await model.applyClean(scopeLabel: scopeLabel, items: items) }
            },
            onRollback: { Task { await model.rollbackLastClean() } },
            onDismissResult: { model.dismissCleanResult() }
        )
    }

    private var idleFallbackView: some View {
        CenteredMessage(
            title: "尚未执行扫描",
            detail: "点击开始只读扫描，检查缓存、日志与构建产物。"
        ) {
            Image(systemName: "sparkles")
                .font(Theme.fontMessageIcon)
                .foregroundStyle(Theme.accent)
                .accessibilityHidden(true)
        } accessory: {
            HStack(spacing: Theme.spacing12) {
                Button("开始扫描") {
                    Task { await model.scan() }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(model.engineIncompatibilityMessage != nil)

                Button("返回概览") {
                    model.openOverview()
                }
                .buttonStyle(GhostButtonStyle())
            }
            .padding(.top, Theme.spacing8)
        }
    }
}

/// 扫描页统一顶栏：52pt 高度，返回按钮旁承接 `正在扫描 -> 扫描完成` 状态标题，与首页左对齐结构一致。
private struct ScanHeaderBar: View {
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isBackHovered = false
    let scanPhase: AppModel.ScanPhase
    let scanStartedAt: Date?
    let lastScan: CompletedScan?
    let isViewingPreviousResults: Bool
    let isShowingCleanResult: Bool
    let isFullScreen: Bool
    let onNavigate: (AppRoute) -> Void
    let onBack: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: Theme.spacing2) {
            Button(action: onBack) {
                Image(systemName: "chevron.left")
                    .font(Theme.fontBody)
                    .foregroundStyle(isBackHovered ? Theme.textPrimary : Theme.textSecondary)
                    .frame(width: ScanStageMetrics.backButtonWidth, height: ScanStageMetrics.backButtonHeight)
                    .background(
                        RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous)
                            .fill(isBackHovered ? Theme.surfaceRaised : Color.clear)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous))
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .help(isShowingCleanResult ? "返回扫描结果 (Esc)" : "返回概览 (Esc)")
            .accessibilityLabel(isShowingCleanResult ? "返回扫描结果" : "返回概览")
            .onHover { hovering in
                isBackHovered = hovering
            }
            .animation(
                reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration),
                value: isBackHovered
            )

            leadingTitle
                .animation(
                    reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration),
                    value: scanPhase
                )

            Spacer(minLength: Theme.spacing16)

            trailingStatus
        }
        .pageHeaderChrome(isFullScreen: isFullScreen)
        .overlay(alignment: .center) {
            if !isShowingCleanResult {
                TopNavPill(
                    selection: .scan,
                    isScanning: scanPhase == .scanning,
                    onSelect: onNavigate
                )
            }
        }
    }

    @ViewBuilder private var leadingTitle: some View {
        if isShowingCleanResult {
            titleText("清理结果")
        } else {
            phaseTitle
        }
    }

    @ViewBuilder private var phaseTitle: some View {
        switch scanPhase {
        case .scanning:
            titleText("正在扫描")

        case .done:
            titleText(lastScan != nil ? "扫描完成" : "扫描")

        case .failed:
            if isViewingPreviousResults, lastScan != nil {
                titleText("上次扫描结果")
            } else {
                titleText("扫描失败", color: Theme.danger)
            }

        case .idle:
            titleText(lastScan != nil ? "扫描完成" : "扫描")
        }
    }

    private func titleText(_ title: String, color: Color = Theme.textPrimary) -> some View {
        Text(title)
            .font(Theme.fontAction)
            .foregroundStyle(color)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private var trailingStatus: some View {
        switch scanPhase {
        case .scanning:
            if let startedAt = scanStartedAt {
                TimelineView(.periodic(from: startedAt, by: ScanStageMetrics.timerInterval)) { timeline in
                    let elapsedSeconds = max(0, Int(timeline.date.timeIntervalSince(startedAt)))
                    let clock = DisplayFormat.elapsedClock(seconds: elapsedSeconds)
                    Text("已用 \(clock)")
                        .font(Theme.fontCaption)
                        .foregroundStyle(Theme.textTertiary(for: contrast))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .animation(
                            reduceMotion ? nil : .easeOut(duration: Theme.numericTransitionDuration),
                            value: clock
                        )
                        .accessibilityLabel("已用时间 \(clock)")
                }
            } else {
                EmptyView()
            }

        case .failed where !isViewingPreviousResults:
            EmptyView()

        case .done, .idle, .failed:
            if let timestamp = lastScan?.plan.generatedAtUnix {
                Text(DisplayFormat.clockTime(unixSeconds: timestamp))
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                    .monospacedDigit()
            } else {
                EmptyView()
            }
        }
    }
}

/// 扫描失败居中视图：展示错误原因（`Theme.danger`）及重试 / 返回 / 查看上次结果操作。
private struct ScanFailedView: View {
    let message: String
    let hasPreviousResult: Bool
    let canRetry: Bool
    let onRetry: () -> Void
    let onBack: () -> Void
    let onViewPrevious: () -> Void

    var body: some View {
        VStack(spacing: Theme.spacing12) {
            Image(systemName: "exclamationmark.triangle")
                .font(Theme.fontMessageIcon)
                .foregroundStyle(Theme.danger)
                .accessibilityHidden(true)

            Text("扫描未能完成")
                .font(Theme.fontTitle)
                .foregroundStyle(Theme.textPrimary)

            Text(message)
                .font(Theme.fontBody)
                .foregroundStyle(Theme.danger)
                .multilineTextAlignment(.center)

            HStack(spacing: Theme.spacing12) {
                Button("重试扫描", action: onRetry)
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(!canRetry)

                Button("返回概览", action: onBack)
                    .buttonStyle(GhostButtonStyle())

                if hasPreviousResult {
                    Button("查看上次扫描结果", action: onViewPrevious)
                        .buttonStyle(GhostButtonStyle())
                }
            }
            .padding(.top, Theme.spacing8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
