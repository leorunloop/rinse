import RinseContract
import SwiftUI

/// 单页顾问对话流：用户暖石胶囊靠右、结论文字直落暖纸无气泡、可执行提案落为嵌入式白瓷卡。
struct AdvisorResultView: View {
    private static let streamMaxWidth: CGFloat = 680
    private static let thinkingAnchorID = "advisor-thinking-anchor"

    let model: AppModel
    @Bindable var advisor: AdvisorViewModel

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Theme.spacing20) {
                    ForEach(advisor.messages) { message in
                        messageRow(message)
                            .id(message.id)
                    }
                    if advisor.isDiagnosing {
                        AdvisorInlineThinkingRow(
                            elapsedText: advisor.elapsedTimeText
                        )
                        .id(Self.thinkingAnchorID)
                    }
                }
                .frame(maxWidth: Self.streamMaxWidth, alignment: .leading)
                .padding(.top, Theme.spacing8)
                .padding(.bottom, Theme.spacing24)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
            .onChange(of: advisor.messages.count) { _, _ in
                scrollToLatest(proxy: proxy)
            }
            .onChange(of: advisor.isDiagnosing) { _, diagnosing in
                if diagnosing { scrollToLatest(proxy: proxy) }
            }
        }
    }

    private func scrollToLatest(proxy: ScrollViewProxy) {
        let targetID = advisor.isDiagnosing ? Self.thinkingAnchorID : advisor.messages.last?.id
        guard let targetID else { return }
        if reduceMotion {
            proxy.scrollTo(targetID, anchor: .bottom)
        } else {
            withAnimation(.easeOut(duration: Theme.transitionDuration)) {
                proxy.scrollTo(targetID, anchor: .bottom)
            }
        }
    }

    @ViewBuilder private func messageRow(_ message: AdvisorChatMessage) -> some View {
        switch message.role {
        case .user:
            HStack {
                Spacer(minLength: Theme.spacing32)
                Text(message.text)
                    .font(Theme.fontBody)
                    .foregroundStyle(Theme.textPrimary)
                    .textSelection(.enabled)
                    .padding(.horizontal, Theme.spacing16)
                    .padding(.vertical, Theme.spacing12)
                    .background(
                        Theme.surfaceRaised,
                        in: RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous)
                    )
            }
        case .assistant:
            VStack(alignment: .leading, spacing: Theme.spacing16) {
                Text(message.text)
                    .font(Theme.fontBody)
                    .foregroundStyle(Theme.textPrimary)
                    .lineSpacing(Theme.spacing4)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if let result = message.result, !result.proposals.isEmpty {
                    AdvisorProposalCard(
                        model: model,
                        advisor: advisor,
                        result: result
                    )
                }
            }
        case .error:
            VStack(alignment: .leading, spacing: Theme.spacing8) {
                HStack(spacing: Theme.spacing8) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(Theme.fontCaption)
                        .foregroundStyle(Theme.danger)
                    Text(message.text)
                        .font(Theme.fontBody)
                        .foregroundStyle(Theme.textSecondary)
                        .textSelection(.enabled)
                }
                HStack(spacing: Theme.spacing12) {
                    Button("重试") {
                        advisor.retryErrorMessage(message, model: model)
                    }
                    .buttonStyle(TextButtonStyle(tint: Theme.accent))

                    Button("管理模型…") {
                        advisor.openProvidersManager()
                    }
                    .buttonStyle(TextButtonStyle(tint: Theme.textSecondary))
                }
                .padding(.leading, Theme.spacing20)
            }
        }
    }
}

/// 嵌入式白瓷护栏校验建议卡（全屏唯一主色按钮承载处）。
private struct AdvisorProposalCard: View {
    let model: AppModel
    @Bindable var advisor: AdvisorViewModel
    let result: AdvisorDiagnosisResult

    @Environment(\.colorSchemeContrast) private var contrast
    @State private var hoveredProposalID: String?

    private var checkedProposals: [AdvisorProposal] {
        advisor.checkedTrashProposals(in: result)
    }

    private var checkedBytes: UInt64 {
        advisor.checkedTrashBytes(in: result)
    }

    private var hasTrashableProposal: Bool {
        result.proposals.contains { $0.actionKind == .trashPath && !$0.isProtected }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            cardHeader
            Hairline(color: Theme.cardBorder)
            proposalList
            Hairline(color: Theme.cardBorder)
            cardFooter
        }
        .cardChrome()
    }

    private var cardHeader: some View {
        HStack {
            Text("护栏校验建议")
                .font(Theme.fontCardTitle)
                .foregroundStyle(Theme.textPrimary)
            Spacer()
            if hasTrashableProposal {
                Text("已选 \(checkedProposals.count) 项 · \(DisplayFormat.byteCount(checkedBytes))")
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                    .monospacedDigit()
            } else {
                Text("共 \(result.proposals.count) 项建议")
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                    .monospacedDigit()
            }
        }
        .padding(.horizontal, Theme.spacing20)
        .padding(.vertical, Theme.spacing12)
    }

    private var proposalList: some View {
        VStack(spacing: 0) {
            ForEach(Array(result.proposals.enumerated()), id: \.element.id) { index, proposal in
                if index > 0 {
                    Hairline()
                        .padding(.horizontal, Theme.spacing20)
                }
                AdvisorInlineProposalRow(
                    proposal: proposal,
                    isChecked: advisor.selectedProposalIDs.contains(proposal.id),
                    isExpanded: advisor.expandedProposalIDs.contains(proposal.id),
                    isHovered: hoveredProposalID == proposal.id,
                    onToggleCheck: { advisor.toggleProposalSelection(proposal) },
                    onToggleExpand: { advisor.toggleProposalExpansion(proposal.id) },
                    onReveal: {
                        if let path = proposal.path { advisor.revealInFinder(path) }
                    },
                    onHoverChanged: { hovering in
                        if hovering {
                            hoveredProposalID = proposal.id
                        } else if hoveredProposalID == proposal.id {
                            hoveredProposalID = nil
                        }
                    }
                )
            }
        }
        .onReliableHover { inside in
            if !inside { hoveredProposalID = nil }
        }
    }

    private var cardFooter: some View {
        HStack(spacing: Theme.spacing12) {
            Text(hasTrashableProposal ? "移入废纸篓可随时撤销" : "已通过本地安全护栏校验")
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textTertiary(for: contrast))
            Spacer()
            if hasTrashableProposal {
                let count = checkedProposals.count
                Button(
                    advisor.isApplyingTrash
                        ? "正在移入废纸篓…"
                        : "移入废纸篓（\(count) 项）"
                ) {
                    Task { await advisor.applyCheckedTrashProposals(in: result, using: model) }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(count == 0 || advisor.isApplyingTrash)
            } else if result.proposals.contains(where: { $0.actionKind == .openSpace }) {
                Button("前往「空间」") {
                    model.openSpace()
                }
                .buttonStyle(SecondaryButtonStyle())
            } else if result.proposals.contains(where: { $0.actionKind == .openUninstall }) {
                Button("前往「卸载」") {
                    model.openUninstall()
                }
                .buttonStyle(SecondaryButtonStyle())
            }
        }
        .padding(.horizontal, Theme.spacing20)
        .padding(.vertical, Theme.spacing12)
    }
}

private struct AdvisorInlineProposalRow: View {
    let proposal: AdvisorProposal
    let isChecked: Bool
    let isExpanded: Bool
    let isHovered: Bool
    let onToggleCheck: () -> Void
    let onToggleExpand: () -> Void
    let onReveal: () -> Void
    let onHoverChanged: (Bool) -> Void

    @Environment(\.colorSchemeContrast) private var contrast

    private var canCheck: Bool {
        proposal.actionKind == .trashPath && !proposal.isProtected
    }

    var body: some View {
        HStack(alignment: .top, spacing: Theme.spacing12) {
            leadingControl
                .padding(.top, Theme.spacing2)

            Button(action: onToggleExpand) {
                VStack(alignment: .leading, spacing: Theme.spacing4) {
                    HStack(spacing: Theme.spacing12) {
                        Text(proposal.title)
                            .font(proposal.path == nil ? Theme.fontBodyMedium : Theme.fontCaptionMono)
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: Theme.spacing8)
                        if proposal.sizeBytes > 0 {
                            Text(DisplayFormat.byteCount(proposal.sizeBytes))
                                .font(Theme.fontTableNumber)
                                .foregroundStyle(Theme.textPrimary)
                                .monospacedDigit()
                        }
                        if proposal.path != nil && isHovered {
                            Button(action: onReveal) {
                                Image(systemName: "folder")
                                    .font(Theme.fontCaption)
                                    .foregroundStyle(Theme.textSecondary)
                            }
                            .buttonStyle(.plain)
                            .help("在 Finder 中显示")
                            .accessibilityLabel("在 Finder 中显示")
                        }
                        badgePill
                    }
                    if isExpanded && !proposal.rationale.isEmpty {
                        Text(proposal.rationale)
                            .font(Theme.fontCaption)
                            .foregroundStyle(Theme.textTertiary(for: contrast))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, Theme.spacing20)
        .padding(.vertical, Theme.spacing12)
        .background(isHovered ? Theme.cardControlFill : Theme.cardControlFill.opacity(0))
        .onReliableHover(perform: onHoverChanged)
    }

    @ViewBuilder private var leadingControl: some View {
        if canCheck {
            SelectionCircleButton(
                isSelected: isChecked,
                accessibilityLabel: isChecked ? "取消选择 \(proposal.title)" : "选择 \(proposal.title)",
                action: onToggleCheck
            )
        } else {
            Image(systemName: proposal.isCaution ? "shield" : "info.circle")
                .font(Theme.fontBody)
                .foregroundStyle(proposal.isCaution ? Theme.caution : Theme.textTertiary(for: contrast))
        }
    }

    private var badgePill: some View {
        let fg: Color =
            if proposal.isCaution {
                Theme.caution
            } else if canCheck {
                Theme.accent
            } else {
                Theme.textTertiary(for: contrast)
            }
        let bg: Color =
            if proposal.isCaution {
                Theme.caution.opacity(Theme.tintFillOpacity)
            } else if canCheck {
                Theme.accentSubtle
            } else {
                Theme.surfaceRaised
            }
        return StatusBadge(
            title: proposal.riskLabel,
            foreground: fg,
            background: bg,
            horizontalPadding: Theme.spacing8
        )
    }
}

/// 原地无框思考行：海盐青极细旋转圆环 + 单行状态文案 + 右侧等宽计时。
private struct AdvisorInlineThinkingRow: View {
    private static let ringSize: CGFloat = 14
    private static let ringLineWidth: CGFloat = 1.75

    let elapsedText: String

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isSpinning = false

    var body: some View {
        HStack(spacing: Theme.spacing8) {
            ZStack {
                Circle()
                    .stroke(Theme.border(for: contrast), lineWidth: Self.ringLineWidth)
                Circle()
                    .trim(from: 0, to: 0.30)
                    .stroke(
                        Theme.accent,
                        style: StrokeStyle(lineWidth: Self.ringLineWidth, lineCap: .round)
                    )
                    .rotationEffect(.degrees(isSpinning ? 360 : 0))
            }
            .frame(width: Self.ringSize, height: Self.ringSize)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.linear(duration: 0.95).repeatForever(autoreverses: false)) {
                    isSpinning = true
                }
            }

            Text("正在结合本地环境推理…")
                .font(Theme.fontBody)
                .foregroundStyle(Theme.textSecondary)

            Spacer(minLength: Theme.spacing12)

            Text(elapsedText)
                .font(Theme.fontCaptionMono)
                .foregroundStyle(Theme.textTertiary(for: contrast))
                .monospacedDigit()
        }
        .padding(.vertical, Theme.spacing4)
    }
}
