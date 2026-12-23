import RinseContract
import SwiftUI

/// 顾问欢迎态主体：纯排版问候 + 紧凑 540pt 2×2 轻透场景卡（无右箭头、无投影）。
struct AdvisorIntroView: View {
    private static let greetingFont = Font.system(size: 25, weight: .semibold)
    private static let promptGridMaxWidth: CGFloat = 540

    private static let featuredPrompts: [AdvisorFeaturedPrompt] = [
        AdvisorFeaturedPrompt(
            id: "disk-growth",
            title: "磁盘最近涨得很快",
            subtitle: "空间占用归因与安全清理",
            symbol: "internaldrive",
            prompt: "磁盘空间最近占用明显增多，请分析主要占用来源并给出可安全清理的建议。"
        ),
        AdvisorFeaturedPrompt(
            id: "memory-pressure",
            title: "哪些进程在吃内存",
            subtitle: "内存压力、Swap 与后台唤醒排查",
            symbol: "gauge.with.dots.needle.67percent",
            prompt: "Mac 最近内存或后台占用偏高，请结合当前内存压力、Swap 与高占用进程给出排查建议。"
        ),
        AdvisorFeaturedPrompt(
            id: "dev-cache",
            title: "清理 AI 与开发缓存",
            subtitle: "Ollama / Xcode / Docker 产物",
            symbol: "chevron.left.forwardslash.chevron.right",
            prompt: "请专项排查开发者与本地 AI 模型缓存（如 Xcode、Ollama、Docker 构建产物）并说明清理影响。"
        ),
        AdvisorFeaturedPrompt(
            id: "system-data",
            title: "系统数据与孤立残留",
            subtitle: "快照、日志与已删应用灰色目录",
            symbol: "cylinder.split.1x2",
            prompt: "macOS「系统数据」或孤立残留占用偏大，请结合当前扫描发现与可清除空间，归因主要来源并给出安全清理建议。"
        ),
    ]

    private static let promptGridColumns: [GridItem] = [
        GridItem(.flexible(), spacing: Theme.spacing12),
        GridItem(.flexible(), spacing: Theme.spacing12),
    ]

    let model: AppModel
    @Bindable var advisor: AdvisorViewModel

    @State private var hoveredPromptID: String?

    var body: some View {
        VStack(spacing: Theme.spacing24) {
            Spacer(minLength: Theme.spacing24)

            Text("有什么需要我帮你看看？")
                .font(Self.greetingFont)
                .foregroundStyle(Theme.textPrimary)
                .multilineTextAlignment(.center)

            LazyVGrid(columns: Self.promptGridColumns, spacing: Theme.spacing12) {
                ForEach(Self.featuredPrompts) { item in
                    AdvisorFeaturedPromptCard(
                        item: item,
                        isHovered: hoveredPromptID == item.id,
                        onHoverChanged: { updateHover(id: item.id, hovering: $0) },
                        action: {
                            advisor.startDiagnosis(
                                query: item.prompt,
                                displayText: item.title,
                                model: model
                            )
                        }
                    )
                }
            }
            .frame(maxWidth: Self.promptGridMaxWidth)
            .onReliableHover { inside in
                if !inside { hoveredPromptID = nil }
            }

            Spacer(minLength: Theme.spacing24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func updateHover(id: String, hovering: Bool) {
        if hovering {
            hoveredPromptID = id
        } else if hoveredPromptID == id {
            hoveredPromptID = nil
        }
    }
}

/// 全局底部 24pt 锚定一体白瓷提问盒（欢迎态与对话态共用，发送时不跳动）。
struct AdvisorComposerCard: View {
    private static let composerInputFont = Font.system(size: 14, weight: .regular)
    private static let stopSquareSize: CGFloat = 10
    private static let stopCornerRadius: CGFloat = 2.5

    let model: AppModel
    @Bindable var advisor: AdvisorViewModel
    @Binding var isModelPickerOpen: Bool
    let onOpenProviders: () -> Void

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var isQueryFocused: Bool
    @State private var isComposerHovered = false
    @State private var isEngineHovered = false
    @State private var isActionHovered = false

    private var hasQueryText: Bool {
        !advisor.queryText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var placeholderText: String {
        advisor.hasConversation
            ? "继续追问你的 Mac 问题…"
            : "描述你的 Mac 症状或问题，例如「为什么最近磁盘掉得很快」…"
    }

    private var compactEngineLabel: String {
        if let provider = advisor.config.activeProvider {
            let trimmedModel = provider.modelID.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmedModel.isEmpty ? provider.displayName : trimmedModel
        }
        return advisor.config.providers.isEmpty ? "配置模型" : "选择模型"
    }

    var body: some View {
        let borderColor: Color =
            if isQueryFocused {
                Theme.focusRing
            } else {
                Theme.cardBorder(for: contrast, isHovered: isComposerHovered)
            }
        let shadowColor = isComposerHovered || isQueryFocused ? Theme.cardShadowHover : Theme.cardShadow

        return VStack(spacing: 0) {
            composerInputRow
            composerToolbar
        }
        .background(
            Theme.surface,
            in: RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous)
                .strokeBorder(borderColor, lineWidth: Theme.hairlineWidth)
        }
        .shadow(
            color: shadowColor,
            radius: Theme.cardShadowRadius,
            x: 0,
            y: Theme.cardShadowY
        )
        .animation(
            reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration),
            value: isQueryFocused
        )
        .animation(
            reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration),
            value: isComposerHovered
        )
        .onReliableHover { isComposerHovered = $0 }
    }

    private var composerInputRow: some View {
        HStack(spacing: Theme.spacing12) {
            TextField(placeholderText, text: $advisor.queryText)
                .textFieldStyle(.plain)
                .font(Self.composerInputFont)
                .foregroundStyle(Theme.textPrimary)
                .focused($isQueryFocused)
                .onSubmit {
                    guard !advisor.isDiagnosing, hasQueryText else { return }
                    isModelPickerOpen = false
                    advisor.startDiagnosis(model: model)
                }

            if !advisor.queryText.isEmpty {
                Button {
                    advisor.queryText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(Theme.fontBody)
                        .foregroundStyle(Theme.textTertiary(for: contrast))
                }
                .buttonStyle(.plain)
                .help("清空输入")
                .accessibilityLabel("清空输入")
            }
        }
        .padding(.horizontal, Theme.spacing20)
        .padding(.top, Theme.spacing16)
        .padding(.bottom, Theme.spacing8)
    }

    private var composerToolbar: some View {
        HStack(spacing: Theme.spacing8) {
            modelPickerTrigger
            Spacer(minLength: Theme.spacing12)
            trailingActionButton
        }
        .padding(.horizontal, Theme.spacing16)
        .padding(.top, Theme.spacing4)
        .padding(.bottom, Theme.spacing12)
    }

    private var modelPickerTrigger: some View {
        let hasActiveModel = advisor.config.activeProvider != nil
        let hasConfiguredProviders = !advisor.config.providers.isEmpty

        return Button {
            if hasConfiguredProviders {
                isModelPickerOpen.toggle()
            } else {
                onOpenProviders()
            }
        } label: {
            HStack(spacing: Theme.spacing6) {
                StatusDot(
                    color: hasActiveModel ? Theme.accent : Theme.textTertiary(for: contrast),
                    diameter: Theme.spaceLegendDot
                )
                Text(compactEngineLabel)
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Image(systemName: hasConfiguredProviders ? "chevron.down" : "chevron.right")
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                    .rotationEffect(.degrees(isModelPickerOpen ? 180 : 0))
            }
            .padding(.horizontal, Theme.spacing8)
            .frame(height: Theme.buttonHeight)
            .background(
                isEngineHovered ? Theme.segmentedHoverFill : Color.clear,
                in: Capsule()
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help(hasConfiguredProviders ? "切换诊断模型" : "前往配置模型与供应商")
        .animation(
            reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration),
            value: isEngineHovered
        )
        .animation(
            reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration),
            value: isModelPickerOpen
        )
        .onReliableHover { isEngineHovered = $0 }
    }

    @ViewBuilder private var trailingActionButton: some View {
        if advisor.isDiagnosing {
            Button {
                advisor.stopDiagnosis()
            } label: {
                ZStack {
                    Circle()
                        .fill(isActionHovered ? Theme.border(for: contrast) : Theme.surfaceRaised)
                    RoundedRectangle(cornerRadius: Self.stopCornerRadius, style: .continuous)
                        .fill(Theme.textPrimary)
                        .frame(width: Self.stopSquareSize, height: Self.stopSquareSize)
                }
                .frame(width: Theme.buttonHeight, height: Theme.buttonHeight)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("停止推理")
            .accessibilityLabel("停止推理")
            .onReliableHover { isActionHovered = $0 }
        } else {
            Button {
                isModelPickerOpen = false
                advisor.startDiagnosis(model: model)
            } label: {
                ZStack {
                    Circle()
                        .fill(hasQueryText ? Theme.accent : Theme.surfaceRaised)
                    Image(systemName: "arrow.up")
                        .font(Theme.fontAction)
                        .foregroundStyle(
                            hasQueryText ? Theme.onAccent : Theme.textTertiary(for: contrast)
                        )
                }
                .frame(width: Theme.buttonHeight, height: Theme.buttonHeight)
                .opacity(hasQueryText && isActionHovered ? Theme.buttonHoverOpacity : 1)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(!hasQueryText)
            .help("发送提问")
            .accessibilityLabel("发送提问")
            .animation(
                reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration),
                value: hasQueryText
            )
            .onReliableHover { isActionHovered = $0 }
        }
    }
}

private struct AdvisorFeaturedPrompt: Identifiable, Sendable {
    let id: String
    let title: String
    let subtitle: String
    let symbol: String
    let prompt: String
}

private struct AdvisorFeaturedPromptCard: View {
    private static let titleFont = Font.system(size: 13.5, weight: .medium)
    private static let subtitleFont = Font.system(size: 11.5, weight: .regular)
    private static let iconFont = Font.system(size: 13.5, weight: .medium)
    private static let cardMinHeight: CGFloat = 64
    private static let restingFillOpacity = 0.45
    private static let hoveredFillOpacity = 0.85
    private static let restingIconBgOpacity = 0.85

    let item: AdvisorFeaturedPrompt
    let isHovered: Bool
    let onHoverChanged: (Bool) -> Void
    let action: () -> Void

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.spacing12) {
                IconBadge(
                    systemName: item.symbol,
                    font: Self.iconFont,
                    foreground: isHovered ? Theme.accent : Theme.textSecondary,
                    background: isHovered
                        ? Theme.accentSubtle
                        : Theme.surfaceRaised.opacity(Self.restingIconBgOpacity),
                    size: Theme.spaceQuickIconSize,
                    shape: .circle
                )

                VStack(alignment: .leading, spacing: Theme.spacing2) {
                    Text(item.title)
                        .font(Self.titleFont)
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    Text(item.subtitle)
                        .font(Self.subtitleFont)
                        .foregroundStyle(Theme.textTertiary(for: contrast))
                        .lineLimit(1)
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, Theme.spacing16)
            .padding(.vertical, Theme.spacing12)
            .frame(maxWidth: .infinity, minHeight: Self.cardMinHeight, alignment: .leading)
            .background(
                Theme.surface.opacity(
                    isHovered ? Self.hoveredFillOpacity : Self.restingFillOpacity
                ),
                in: RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous)
                    .strokeBorder(
                        Theme.cardBorder(for: contrast, isHovered: isHovered),
                        lineWidth: Theme.hairlineWidth
                    )
            }
            .contentShape(RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous))
        }
        .buttonStyle(.plain)
        .help("\(item.title) · \(item.subtitle)")
        .animation(
            reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration),
            value: isHovered
        )
        .onReliableHover(perform: onHoverChanged)
    }
}
