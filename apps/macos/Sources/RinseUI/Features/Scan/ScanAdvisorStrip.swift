import RinseContract
import SwiftUI

/// 清理页右侧可收起的「智能顾问」检视栏：与左侧分类导览卡对称等高，
/// 平时收起不占空间，展开后承接全局摘要、净释放估算与策略切换，点击列表任意行则切到该项深度检视。
struct ScanAdvisorStrip: View {
    enum StateKind: Equatable {
        /// 尚未配置任何模型供应商时的轻量引导态。
        case unconfigured
        /// 请求或解析失败时的提示态。
        case failed(String)
        /// 模型分析完成后的摘要与策略勾选态。
        case ready(ScanAdvisorResult)
    }

    static let inspectorWidth: CGFloat = 224
    private static let bodyLineSpacing: CGFloat = 3
    private static let rowCornerRadius: CGFloat = Theme.radiusRow

    @Environment(\.colorSchemeContrast) private var contrast
    @State private var hoveredStrategyID: String?

    let state: StateKind?
    let inspectedFinding: ScanInspectedFinding?
    let strategies: [ScanAdvisorStrategy]
    let activeStrategyID: String?
    let activeStrategyHint: String?
    let savingsEstimate: ScanSavingsEstimate
    let isAnalyzingSingleFinding: Bool
    let singleFindingError: String?
    let hasConfiguredAdvisor: Bool
    let isCleaning: Bool
    let isInspectedFindingCleaned: Bool
    let onSelectStrategy: (ScanAdvisorStrategy) -> Void
    let onClearInspection: () -> Void
    let onDeepDiagnoseFinding: (ScanInspectedFinding) -> Void
    let onExcludeFinding: (String) -> Void
    let onCleanFinding: (ScanInspectedFinding) -> Void
    let onAskAboutFinding: (ScanInspectedFinding) -> Void
    let onOpenProviders: () -> Void
    let onContinueInAdvisor: () -> Void
    let onRetry: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            inspectorHeader

            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: Theme.spacing16) {
                    if let inspectedFinding {
                        ScanAdvisorFindingDetailBody(
                            item: inspectedFinding,
                            isAnalyzingThisFinding: isAnalyzingSingleFinding,
                            diagnosisError: singleFindingError
                        )
                    } else if let state {
                        switch state {
                        case .unconfigured:
                            unconfiguredBody
                        case .failed(let message):
                            failedBody(message: message)
                        case .ready(let result):
                            readyBody(result: result)
                        }
                    }
                }
                .padding(.horizontal, Theme.spacing16)
                .padding(.bottom, Theme.spacing16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.never)

            Spacer(minLength: 0)

            inspectorFooter
        }
        .frame(width: Self.inspectorWidth)
        .frame(maxHeight: .infinity)
        .cardChrome()
    }

    private var inspectorHeader: some View {
        HStack(spacing: Theme.spacing6) {
            if inspectedFinding != nil {
                if state != nil {
                    headerIconButton(
                        systemName: "chevron.left",
                        help: "返回推荐方案",
                        action: onClearInspection
                    )
                }
            } else {
                Image(systemName: "sparkles")
                    .font(Theme.fontBodyMedium)
                    .foregroundStyle(Theme.accent)

                Text("智能顾问")
                    .font(Theme.fontBodyMedium)
                    .foregroundStyle(Theme.textPrimary)
            }

            Spacer(minLength: Theme.spacing4)

            if let inspectedFinding {
                headerIconButton(
                    systemName: "eye.slash",
                    help: "不再扫描此项（可在「设置 → 排除路径」中恢复）",
                    accessibilityLabel: "不再扫描此项"
                ) {
                    onExcludeFinding(inspectedFinding.finding.path)
                }
                headerIconButton(
                    systemName: "arrow.clockwise",
                    help: hasConfiguredAdvisor ? "抽样目录深度诊断" : "配置模型以深度诊断",
                    isDisabled: hasConfiguredAdvisor && isAnalyzingSingleFinding
                ) {
                    if hasConfiguredAdvisor {
                        onDeepDiagnoseFinding(inspectedFinding)
                    } else {
                        onOpenProviders()
                    }
                }
            } else if case .ready = state {
                headerIconButton(
                    systemName: "arrow.clockwise",
                    help: "重新分析本次扫描",
                    action: onRetry
                )
            }

            headerIconButton(
                systemName: "xmark",
                help: "收起检视栏",
                action: onDismiss
            )
        }
        .padding(.horizontal, Theme.spacing16)
        .padding(.top, Theme.spacing16)
        .padding(.bottom, Theme.spacing12)
    }

    private func headerIconButton(
        systemName: String,
        help: String,
        accessibilityLabel: String? = nil,
        isDisabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(Theme.fontMicro)
                .foregroundStyle(Theme.textTertiary(for: contrast))
                .frame(width: Theme.spacing20, height: Theme.spacing20)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressedOpacityButtonStyle())
        .disabled(isDisabled)
        .opacity(isDisabled ? Theme.disabledOpacity : 1)
        .help(help)
        .accessibilityLabel(accessibilityLabel ?? help)
    }

    private var unconfiguredBody: some View {
        VStack(alignment: .leading, spacing: Theme.spacing8) {
            Text("尚未配置模型供应商")
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textPrimary)

            Text("未配置模型也可直接「一键清理」默认安全项；配置模型后可查看每项删除影响，并按保守或激进策略一键勾选。")
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textSecondary)
                .lineSpacing(Self.bodyLineSpacing)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func failedBody(message: String) -> some View {
        VStack(alignment: .leading, spacing: Theme.spacing8) {
            HStack(spacing: Theme.spacing6) {
                Image(systemName: "exclamationmark.triangle")
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.caution)

                Text("本次分析未完成")
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textPrimary)
            }

            Text(message)
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textSecondary)
                .lineSpacing(Self.bodyLineSpacing)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func readyBody(result: ScanAdvisorResult) -> some View {
        VStack(alignment: .leading, spacing: Theme.spacing16) {
            VStack(alignment: .leading, spacing: Theme.spacing12) {
                Text(result.summary)
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textPrimary)
                    .lineSpacing(Self.bodyLineSpacing)
                    .fixedSize(horizontal: false, vertical: true)

                if savingsEstimate.totalBytes > 0 {
                    ScanSavingsBarSection(estimate: savingsEstimate)
                }
            }

            if !strategies.isEmpty {
                Hairline(color: Theme.borderSubtle)

                VStack(alignment: .leading, spacing: Theme.spacing8) {
                    Text("清理策略")
                        .font(Theme.fontMicro)
                        .foregroundStyle(Theme.textTertiary(for: contrast))

                    VStack(spacing: Theme.spacing2) {
                        ForEach(strategies) { strategy in
                            let isActive = activeStrategyID == strategy.id
                            ScanAdvisorStrategyRow(
                                strategy: strategy,
                                isActive: isActive,
                                isHovered: hoveredStrategyID == strategy.id,
                                cornerRadius: Self.rowCornerRadius,
                                onHoverChanged: { hoveredStrategyID.updateHover(strategy.id, isHovered: $0) }
                            ) {
                                onSelectStrategy(strategy)
                            }
                            .help(isActive ? (activeStrategyHint ?? "") : "")
                        }
                    }
                    .onReliableHover { inside in
                        if !inside { hoveredStrategyID = nil }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var inspectorFooter: some View {
        Group {
            if let inspectedFinding {
                HStack(spacing: Theme.spacing8) {
                    ScanAdvisorFooterButton(
                        icon: "bubble.left",
                        title: "继续对话",
                        action: { onAskAboutFinding(inspectedFinding) }
                    )

                    ScanAdvisorFooterButton(
                        icon: isInspectedFindingCleaned ? "checkmark" : "trash",
                        title: isInspectedFindingCleaned ? "已清理" : "清理此项",
                        isPrimary: !isInspectedFindingCleaned,
                        action: { onCleanFinding(inspectedFinding) }
                    )
                    .disabled(isCleaning || isInspectedFindingCleaned)
                    .help(
                        isInspectedFindingCleaned
                            ? "这一项已移入废纸篓"
                            : "仅将当前检视的这一项移入废纸篓（完成后可撤销）"
                    )
                }
            } else {
                switch state {
                case .ready:
                    ScanAdvisorFooterButton(
                        icon: "bubble.left",
                        title: "继续对话",
                        action: onContinueInAdvisor
                    )
                    .help("带着本次扫描结果前往智能顾问深入对话")
                case .unconfigured:
                    ScanAdvisorFooterButton(
                        icon: "slider.horizontal.3",
                        title: "去配置模型",
                        action: onOpenProviders
                    )
                case .failed:
                    ScanAdvisorFooterButton(
                        icon: "arrow.clockwise",
                        title: "重试分析",
                        action: onRetry
                    )
                case nil:
                    EmptyView()
                }
            }
        }
        .padding(.horizontal, Theme.spacing16)
        .padding(.bottom, Theme.spacing16)
    }
}

private struct ScanAdvisorStrategyRow: View {
    let strategy: ScanAdvisorStrategy
    let isActive: Bool
    let isHovered: Bool
    let cornerRadius: CGFloat
    let onHoverChanged: (Bool) -> Void
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        Button(action: action) {
            HStack(spacing: Theme.spacing6) {
                Text(strategy.title)
                    .font(isActive ? Theme.fontBodyMedium : Theme.fontCaption)
                    .foregroundStyle(isActive ? Theme.accent : Theme.textPrimary)
                    .lineLimit(1)

                Spacer(minLength: Theme.spacing4)

                Text(DisplayFormat.byteCount(strategy.bytes))
                    .font(Theme.fontCaption)
                    .fontWeight(isActive ? .semibold : .regular)
                    .foregroundStyle(isActive ? Theme.accent : Theme.textSecondary)
                    .monospacedDigit()
                    .fixedSize()
            }
            .padding(.horizontal, Theme.spacing12)
            .padding(.vertical, Theme.spacing8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .listRowBackground(isSelected: isActive, isHovered: isHovered, cornerRadius: cornerRadius)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onReliableHover(perform: onHoverChanged)
        .animation(reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration), value: isActive)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}

/// 检视栏底部按钮：支持主操作（海盐青实底）与次级操作（暖白微边圆角矩形）。
private struct ScanAdvisorFooterButton: View {
    private static let buttonHeight: CGFloat = 34
    private static let cornerRadius: CGFloat = Theme.spacing8

    let icon: String
    let title: String
    var isPrimary = false
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
        let activeHover = isHovered && isEnabled

        Button(action: action) {
            HStack(spacing: Theme.spacing4) {
                Image(systemName: icon)
                    .font(Theme.fontCaption)
                    .foregroundStyle(
                        isPrimary
                            ? Theme.onAccent
                            : (activeHover ? Theme.textPrimary : Theme.textSecondary)
                    )
                Text(title)
                    .font(Theme.fontCaption)
                    .fontWeight(isPrimary ? .medium : .regular)
                    .foregroundStyle(isPrimary ? Theme.onAccent : Theme.textPrimary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .frame(height: Self.buttonHeight)
            .background(
                isPrimary
                    ? (activeHover ? Theme.accent.opacity(Theme.buttonHoverOpacity) : Theme.accent)
                    : (activeHover ? Theme.surfaceRaised : Theme.surfaceSubtle),
                in: shape
            )
            .overlay {
                if !isPrimary {
                    shape.strokeBorder(
                        Theme.cardBorder(for: contrast, isHovered: activeHover),
                        lineWidth: Theme.hairlineWidth
                    )
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(PressedOpacityButtonStyle())
        .opacity(isEnabled ? 1 : Theme.disabledOpacity)
        .onReliableHover { isHovered = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration), value: activeHover)
    }
}
