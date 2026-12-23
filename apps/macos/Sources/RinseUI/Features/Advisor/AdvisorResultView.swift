import RinseContract
import SwiftUI

/// 顾问诊断结果态：严格复用 `SpaceView` 的开放摘要头 + 非对称双栏工作台（左清单 + 右 324pt 检查器）。
struct AdvisorResultView: View {
    let model: AppModel
    @Bindable var advisor: AdvisorViewModel
    let result: AdvisorDiagnosisResult
    let onExcludePath: (String) async -> Void

    @Environment(\.colorSchemeContrast) private var contrast
    @State private var hoveredProposalID: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: Theme.cardGap) {
                resultHero
                if !result.slices.isEmpty {
                    attributionGauge
                }
                workbenchSplit
            }
            Spacer(minLength: Theme.cardGap)
            AdvisorSafetyFooter()
        }
    }

    // MARK: 上段 · 开放式归因摘要头

    private var resultHero: some View {
        HStack(alignment: .center, spacing: Theme.spacing16) {
            VStack(alignment: .leading, spacing: Theme.spacing4) {
                let parts = DisplayFormat.byteParts(result.reclaimableBytes)
                HStack(alignment: .firstTextBaseline, spacing: Theme.spacing4) {
                    Text(parts.value)
                        .font(Theme.fontHero)
                        .tracking(Theme.trackingHero)
                        .monospacedDigit()
                        .foregroundStyle(Theme.textPrimary)
                    Text(parts.unit)
                        .font(Theme.fontTitle)
                        .foregroundStyle(Theme.textTertiary(for: contrast))
                    Text(heroSubtitle)
                        .font(Theme.fontBody)
                        .foregroundStyle(Theme.textSecondary)
                        .padding(.leading, Theme.spacing4)
                }
                Text(result.summary)
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(2)
            }
            Spacer(minLength: Theme.spacing16)
            HStack(spacing: Theme.spacing12) {
                Button("重新提问…") {
                    advisor.returnToIntro()
                }
                .buttonStyle(SecondaryButtonStyle())

                let checkedCount = advisor.checkedTrashProposals.count
                Button(
                    advisor.isApplyingTrash
                        ? "正在移入废纸篓…"
                        : "移入废纸篓（\(checkedCount) 项）"
                ) {
                    Task { await advisor.applyCheckedTrashProposals(using: model) }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(checkedCount == 0 || advisor.isApplyingTrash)
            }
            .fixedSize()
        }
    }

    private var heroSubtitle: String {
        let count = result.proposals.count
        if result.totalAttributedBytes > 0 {
            let total = DisplayFormat.byteCount(result.totalAttributedBytes)
            return "/ 共归因 \(total) · \(count) 项已过护栏校验"
        }
        return "/ \(count) 项已过本地安全护栏校验"
    }

    // MARK: 分段归因条

    private var attributionGauge: some View {
        let total = max(result.slices.reduce(UInt64(0)) { $0 + $1.bytes }, 1)
        let colors: [Color] = [Theme.accent, Theme.spaceProtectedFill, Theme.spacePurgeableFill]
        return VStack(alignment: .leading, spacing: Theme.spacing8) {
            GeometryReader { proxy in
                let gap = Theme.spacingSegmentGap
                let count = result.slices.count
                let usable = max(proxy.size.width - CGFloat(max(count - 1, 0)) * gap, 0)
                HStack(spacing: gap) {
                    ForEach(Array(result.slices.enumerated()), id: \.element.id) { idx, slice in
                        let ratio = Double(slice.bytes) / Double(total)
                        let width = max(usable * ratio, 4)
                        RoundedRectangle(cornerRadius: Theme.radiusSegment, style: .continuous)
                            .fill(colors[idx % colors.count])
                            .frame(width: width, height: Theme.spaceBarHeight)
                    }
                }
            }
            .frame(height: Theme.spaceBarHeight)

            HStack(spacing: Theme.spacing16) {
                ForEach(Array(result.slices.enumerated()), id: \.element.id) { idx, slice in
                    HStack(spacing: Theme.spacing4) {
                        StatusDot(color: colors[idx % colors.count], diameter: Theme.spaceLegendDot)
                        Text("\(slice.title) \(DisplayFormat.byteCount(slice.bytes))")
                            .font(Theme.fontCaption)
                            .foregroundStyle(Theme.textSecondary)
                            .monospacedDigit()
                    }
                }
            }
        }
    }

    // MARK: 双栏主工作台（左清单 + 右 324pt 检查器）

    private var workbenchSplit: some View {
        HStack(alignment: .top, spacing: Theme.cardGap) {
            proposalListCard
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            inspectorCard
                .frame(width: Theme.spaceInspectorWidth)
                .frame(maxHeight: .infinity)
        }
        .frame(maxHeight: .infinity)
    }

    private var proposalListCard: some View {
        BentoCard(padding: Theme.spacing8) {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("护栏校验后的建议清单")
                        .font(Theme.fontCardTitle)
                        .foregroundStyle(Theme.textPrimary)
                    Spacer()
                    Text(
                        "已选 \(advisor.checkedTrashProposals.count) 项 · \(DisplayFormat.byteCount(advisor.checkedTrashBytes))"
                    )
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                    .monospacedDigit()
                }
                .padding(.horizontal, Theme.spacing8)
                .padding(.vertical, Theme.spacing8)

                Hairline()
                    .padding(.bottom, Theme.spacing8)

                ScrollView {
                    LazyVStack(spacing: Theme.spacing4) {
                        ForEach(result.proposals) { proposal in
                            AdvisorProposalRow(
                                proposal: proposal,
                                isChecked: advisor.selectedProposalIDs.contains(proposal.id),
                                isSelected: advisor.inspectedProposal?.id == proposal.id,
                                isHovered: hoveredProposalID == proposal.id,
                                onToggleCheck: { advisor.toggleProposalSelection(proposal) },
                                onSelect: { advisor.inspectedProposalID = proposal.id },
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
                }
                .onReliableHover { inside in
                    if !inside { hoveredProposalID = nil }
                }
            }
        }
    }

    private var inspectorCard: some View {
        BentoCard(padding: Theme.spacing16) {
            if let item = advisor.inspectedProposal {
                VStack(alignment: .leading, spacing: Theme.spacing16) {
                    inspectorHeader(item)
                    Hairline()
                    inspectorMetadata(item)
                    inspectorRationale(item)
                    Spacer(minLength: Theme.spacing8)
                    inspectorActions(item)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                Text("选择左侧条目查看护栏与决策依据")
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func inspectorHeader(_ item: AdvisorProposal) -> some View {
        HStack(spacing: Theme.spacing12) {
            IconBadge(
                systemName: symbol(for: item.actionKind),
                font: Theme.fontTitle,
                size: Theme.spaceInspectorHeaderIconSize
            )
            VStack(alignment: .leading, spacing: Theme.spacing2) {
                Text(shortTitle(item.title))
                    .font(Theme.fontCardTitle)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(item.sizeBytes > 0 ? DisplayFormat.byteCount(item.sizeBytes) : item.riskLabel)
                    .font(Theme.fontInspectorHero)
                    .foregroundStyle(Theme.textPrimary)
                    .monospacedDigit()
            }
        }
    }

    private func inspectorMetadata(_ item: AdvisorProposal) -> some View {
        VStack(spacing: Theme.spacing8) {
            KeyValueRow(label: "状态", value: item.lastAccessedText, truncationMode: .middle)
            KeyValueRow(label: "来源", value: item.sourceText, truncationMode: .middle)
            KeyValueRow(
                label: "护栏核验",
                value: item.guardStatusText,
                valueColor: item.isProtected ? Theme.textPrimary : Theme.accent,
                truncationMode: .middle
            )
        }
    }

    private func inspectorRationale(_ item: AdvisorProposal) -> some View {
        VStack(alignment: .leading, spacing: Theme.spacing6) {
            Label("AI 决策依据", systemImage: "sparkles")
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textSecondary)
            Text(item.rationale)
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(Theme.spacing12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Theme.surfaceSubtle,
            in: RoundedRectangle(cornerRadius: Theme.radiusSurface, style: .continuous)
        )
    }

    private func inspectorActions(_ item: AdvisorProposal) -> some View {
        VStack(spacing: Theme.spacing8) {
            if let path = item.path {
                Button("在 Finder 中显示") {
                    advisor.revealInFinder(path)
                }
                .buttonStyle(SecondaryButtonStyle())
                .frame(maxWidth: .infinity)

                Button("加入排除列表") {
                    Task {
                        await onExcludePath(path)
                        advisor.showToast(tone: .success, message: "已将该路径加入全局排除列表。")
                    }
                }
                .buttonStyle(TextButtonStyle())
            } else if item.actionKind == .openSpace {
                Button("前往「空间」透视") {
                    model.openSpace()
                }
                .buttonStyle(SecondaryButtonStyle())
                .frame(maxWidth: .infinity)
            } else if item.actionKind == .openUninstall {
                Button("前往「卸载」检查残留") {
                    model.openUninstall()
                }
                .buttonStyle(SecondaryButtonStyle())
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func symbol(for kind: AdvisorActionKind) -> String {
        switch kind {
        case .trashPath: "folder"
        case .addExclusion: "shield"
        case .manualGuidance: "info.circle"
        case .openSpace: "internaldrive"
        case .openUninstall: "square.stack.3d.up"
        }
    }

    private func shortTitle(_ raw: String) -> String {
        let last = URL(fileURLWithPath: raw).lastPathComponent
        return last.isEmpty ? raw : last
    }
}

private struct AdvisorProposalRow: View {
    let proposal: AdvisorProposal
    let isChecked: Bool
    let isSelected: Bool
    let isHovered: Bool
    let onToggleCheck: () -> Void
    let onSelect: () -> Void
    let onHoverChanged: (Bool) -> Void

    @Environment(\.colorSchemeContrast) private var contrast

    private var canCheck: Bool {
        proposal.actionKind == .trashPath && !proposal.isProtected
    }

    var body: some View {
        HStack(spacing: Theme.spacing12) {
            leadingControl
            Button(action: onSelect) {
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
                            .foregroundStyle(Theme.textSecondary)
                            .monospacedDigit()
                    }
                    badgePill
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        }
        .padding(.horizontal, Theme.spacing8)
        .padding(.vertical, Theme.spacing8)
        .listRowBackground(isSelected: isSelected, isHovered: isHovered)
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
        return Text(proposal.riskLabel)
            .font(Theme.fontMicro)
            .foregroundStyle(fg)
            .padding(.horizontal, Theme.spacing8)
            .padding(.vertical, Theme.spacing2)
            .background(bg, in: RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous))
    }
}
