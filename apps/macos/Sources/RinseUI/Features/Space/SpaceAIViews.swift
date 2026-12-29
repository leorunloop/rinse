import RinseContract
import SwiftUI

/// 列表行内使用的三态 AI 判别微徽标，与 `SpaceTagChip` 保持同一视觉体量。
struct SpaceVerdictBadge: View {
    let verdict: SpaceVerdictKind

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        StatusBadge(title: label, foreground: foreground, background: background)
    }

    private var label: String {
        switch verdict {
        case .delete: "建议删除"
        case .review: "需确认"
        case .keep: "保留"
        }
    }

    private var foreground: Color {
        switch verdict {
        case .delete: Theme.accent
        case .review: Theme.caution
        case .keep: Theme.textTertiary(for: contrast)
        }
    }

    private var background: Color {
        switch verdict {
        case .delete: Theme.accent.opacity(Theme.tintFillOpacity)
        case .review: Theme.caution.opacity(Theme.tintFillOpacity)
        case .keep: Theme.surfaceSubtle
        }
    }
}

/// 放在空间左卡顶栏工具区的「AI 判别」轻量胶囊按钮。
struct SpaceAIActionButton: View {
    let isAnalyzing: Bool
    var progressLabel: String? = nil
    let isDisabled: Bool
    let action: () -> Void

    @Environment(\.colorSchemeContrast) private var contrast
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.spacing4) {
                if isAnalyzing {
                    ProgressView()
                        .controlSize(.mini)
                } else {
                    Image(systemName: "sparkles")
                        .font(Theme.fontMicro)
                }
                Text(
                    isAnalyzing
                        ? (progressLabel.map { "分析中 \($0)…" } ?? "分析中…")
                        : "AI 判别"
                )
                .font(Theme.fontCaption)
                .monospacedDigit()
            }
            .foregroundStyle(Theme.accent)
            .padding(.horizontal, Theme.spacing8)
            .padding(.vertical, Theme.spacing4)
            .background(
                Theme.accentSubtle,
                in: RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous)
                    .strokeBorder(
                        Theme.accent.opacity(
                            isHovered || contrast == .increased
                                ? Theme.tintBorderOpacity
                                : Theme.tintFillOpacity
                        ),
                        lineWidth: Theme.hairlineWidth
                    )
            }
        }
        .buttonStyle(PressedOpacityButtonStyle())
        .disabled(isDisabled)
        .opacity(isDisabled ? Theme.disabledOpacity : 1)
        .fixedSize()
        .onReliableHover { isHovered = $0 }
        .help(isAnalyzing ? "点击取消当前空间 AI 判别" : "分析当前列表哪些文件可删、哪些应保留")
    }
}

/// 批量判别完成后的 36pt 轻量筛选与批量暂存摘要条。
struct SpaceAIFilterStrip: View {
    let counts: SpaceVerdictCounts
    let totalEntryCount: Int
    let selectedFilter: SpaceVerdictFilter
    let isAnalyzing: Bool
    let onSelectFilter: (SpaceVerdictFilter) -> Void
    let onStageDeletions: () -> Void
    let onReanalyze: () -> Void

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        HStack(spacing: Theme.spacing8) {
            ScrollView(.horizontal) {
                HStack(spacing: Theme.spacing6) {
                    SpaceAIFilterChipButton(
                        title: "全部",
                        isActive: selectedFilter == .all
                    ) { onSelectFilter(.all) }
                    SpaceAIFilterChipButton(
                        title: counts.deleteCount > 0
                            ? "建议删除 \(counts.deleteCount) · \(DisplayFormat.byteCount(counts.deleteBytes))"
                            : "建议删除 0",
                        isActive: selectedFilter == .delete
                    ) { onSelectFilter(.delete) }
                    SpaceAIFilterChipButton(
                        title: "需确认 \(counts.reviewCount)",
                        isActive: selectedFilter == .review
                    ) { onSelectFilter(.review) }
                    SpaceAIFilterChipButton(
                        title: "保留 \(counts.keepCount)",
                        isActive: selectedFilter == .keep
                    ) { onSelectFilter(.keep) }
                }
            }
            .scrollIndicators(.never)

            Spacer(minLength: Theme.spacing8)

            if isAnalyzing || counts.totalAnalyzed < totalEntryCount {
                Text("已分析 \(counts.totalAnalyzed)/\(totalEntryCount)")
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                    .monospacedDigit()
                    .fixedSize()
            }

            if counts.deleteCount > 0 {
                Button("选中建议删除", action: onStageDeletions)
                    .buttonStyle(TintedPillButtonStyle())
                    .fixedSize()
                    .help("将当前列表所有「建议删除」项加入待清理清单（删除前仍需确认）")
            }

            SpaceAIIconRefreshButton(
                isAnalyzing: isAnalyzing,
                helpText: isAnalyzing ? "点击取消剩余分析" : "重新分析当前列表",
                accessibilityLabel: isAnalyzing ? "取消剩余分析" : "重新分析当前列表",
                action: onReanalyze
            )
        }
        .padding(.horizontal, Theme.spacing16)
        .padding(.vertical, Theme.spacing6)
        .background(Theme.surfaceSubtle)
    }
}

/// 顶部按问题分类聚合的「AI 清理方案」轻量条：把同类建议删除项聚成可一键暂存的胶囊。
struct SpaceAIActionPlanStrip: View {
    let groups: [SpaceActionPlanGroup]
    let onStageGroup: (SpaceActionPlanGroup) -> Void

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        HStack(spacing: Theme.spacing8) {
            Text("清理方案")
                .font(Theme.fontMicro)
                .foregroundStyle(Theme.textTertiary(for: contrast))
                .fixedSize()

            ScrollView(.horizontal) {
                HStack(spacing: Theme.spacing6) {
                    ForEach(groups) { group in
                        SpaceAIActionPlanPill(group: group) {
                            onStageGroup(group)
                        }
                    }
                }
            }
            .scrollIndicators(.never)
            .overlay(alignment: .trailing) {
                LinearGradient(
                    colors: [Theme.surfaceSubtle.opacity(0), Theme.surfaceSubtle],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(width: Theme.spacing20)
                .allowsHitTesting(false)
            }
        }
        .padding(.horizontal, Theme.spacing16)
        .padding(.vertical, Theme.spacing6)
        .background(Theme.surfaceSubtle)
    }
}

/// 空间右侧检查器内的「AI 判别」卡片：展示用途、删除影响、重建能力、判断条件与单条触发入口。
struct SpaceInspectorAISection: View {
    let verdict: SpaceEntryVerdict?
    let isAnalyzing: Bool
    let onAnalyzeSingle: () -> Void
    let onOpenAdvisorProviders: () -> Void

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spacing8) {
            if let verdict {
                verdictContent(verdict)
            } else if isAnalyzing {
                analyzingRow
            } else {
                emptyPromptRow
            }
        }
        .padding(Theme.spacing12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Theme.surfaceSubtle,
            in: RoundedRectangle(cornerRadius: Theme.radiusSurface, style: .continuous)
        )
    }

    private func verdictContent(_ verdict: SpaceEntryVerdict) -> some View {
        VStack(alignment: .leading, spacing: Theme.spacing8) {
            HStack(spacing: Theme.spacing6) {
                SpaceVerdictBadge(verdict: verdict.verdict)
                if let category = verdict.category, !category.isEmpty {
                    Text(category)
                        .font(Theme.fontMicro)
                        .foregroundStyle(Theme.textSecondary)
                        .padding(.horizontal, Theme.spacing6)
                        .padding(.vertical, Theme.spacing2)
                        .background(Theme.surface, in: Capsule())
                        .fixedSize()
                }
                Text(verdict.canRebuild ? "可重新获取/重建" : "删后不可恢复")
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                Spacer(minLength: Theme.spacing4)
                SpaceAIIconRefreshButton(
                    isAnalyzing: isAnalyzing,
                    isDisabled: isAnalyzing,
                    helpText: "重新判别此项",
                    accessibilityLabel: "重新判别此项",
                    action: onAnalyzeSingle
                )
            }

            Text(verdict.whatIsIt)
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)

            Text(verdict.impact)
                .font(Theme.fontMicro)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            if let decisionHint = verdict.decisionHint, !decisionHint.isEmpty {
                HStack(alignment: .top, spacing: Theme.spacing4) {
                    Image(systemName: "lightbulb")
                        .font(Theme.fontMicro)
                        .foregroundStyle(Theme.caution)
                    Text(decisionHint)
                        .font(Theme.fontMicro)
                        .foregroundStyle(Theme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, Theme.spacing8)
                .padding(.vertical, Theme.spacing6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    Theme.caution.opacity(Theme.tintFillOpacity),
                    in: RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous)
                )
            }

            if let guardReason = verdict.guardReason {
                HStack(spacing: Theme.spacing4) {
                    Image(systemName: "lock.shield")
                        .font(Theme.fontMicro)
                        .foregroundStyle(Theme.accent)
                    Text("本地护栏已锁定：\(guardReason)")
                        .font(Theme.fontMicro)
                        .foregroundStyle(Theme.textTertiary(for: contrast))
                }
            } else if verdict.isOfflineHeuristic {
                HStack(spacing: Theme.spacing4) {
                    Text("离线规则判别")
                        .font(Theme.fontMicro)
                        .foregroundStyle(Theme.textTertiary(for: contrast))
                    Spacer(minLength: Theme.spacing4)
                    Button("配置模型…", action: onOpenAdvisorProviders)
                        .buttonStyle(AccentLinkButtonStyle(font: Theme.fontMicro))
                        .fixedSize()
                }
            }
        }
    }

    private var analyzingRow: some View {
        HStack(spacing: Theme.spacing8) {
            ProgressView()
                .controlSize(.small)
            Text("正在判别此项用途与删除风险…")
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textSecondary)
        }
    }

    private var emptyPromptRow: some View {
        HStack(spacing: Theme.spacing8) {
            Image(systemName: "sparkles")
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.accent)
            Text("不确定能不能删？")
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textSecondary)
            Spacer(minLength: Theme.spacing4)
            Button("AI 判别", action: onAnalyzeSingle)
                .buttonStyle(AccentLinkButtonStyle(font: Theme.fontCaption))
                .fixedSize()
        }
    }
}
