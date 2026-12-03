import RinseContract
import SwiftUI

/// 扫描结果页紧凑摘要头：左侧「主数字 + 单位 + 眉题」自然成句、次级遥测紧随其下，
/// 右侧只留重扫操作，收束于 8pt 分段构成条。
struct ScanSummaryHero: View {
    @Environment(\.colorSchemeContrast) private var contrast

    let plan: Plan
    let segments: [ScanDomainSummary]
    let selectedCategory: ScanResultCategory?
    let isShowingStaleFromFailure: Bool
    let onSelectCategory: (ScanResultCategory) -> Void
    let onRescan: () -> Void

    var body: some View {
        let parts = DisplayFormat.byteParts(plan.reclaimableBytes)

        VStack(alignment: .leading, spacing: Theme.spacing12) {
            HStack(alignment: .center, spacing: Theme.spacing16) {
                headlineCluster(parts: parts)

                Spacer(minLength: Theme.spacing16)

                rescanButton
            }
            .help(plan.resultsSummaryHelp)

            if !segments.isEmpty {
                ScanCompositionBar(
                    segments: segments,
                    selectedCategory: selectedCategory,
                    onSelect: onSelectCategory
                )
            }
        }
    }

    /// 左对齐双行：第一行是一句读得通的「体积 + 对象」，第二行归位遍历遥测。
    ///
    /// 两行间距只有 ``Theme/spacing4``——它们是同一组读数；与下方构成条之间才用 ``Theme/spacing12``。
    private func headlineCluster(parts: (value: String, unit: String)) -> some View {
        VStack(alignment: .leading, spacing: Theme.spacing4) {
            headlineSentence(parts: parts)

            Text(plan.resultsMetaCaption)
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textTertiary(for: contrast))
                .monospacedDigit()
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilitySummary(parts: parts))
    }

    /// 单基线读数：`67.5 GB  可释放 · 建议清理 91 / 206 项`。
    ///
    /// 三层光学间距逐段显式给出，读起来才不是一串贴死的字：
    /// 数值与单位 ``Theme/spacing6``（同一数值的两半，略松但不断开）、
    /// 数值组与说明组 ``Theme/spacing12``（换了一层意思，需要明显停顿）、
    /// 眉题与数量口径两侧各 ``Theme/spacing4``（中点 `·` 恰好居中）。
    private func headlineSentence(parts: (value: String, unit: String)) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(parts.value)
                .font(Theme.fontScanHero)
                .foregroundStyle(Theme.textPrimary)
                .monospacedDigit()
                // 抵消大数字字形框左侧自带留白，使其外缘与下方遥测、构成条、图例圆点同轴。
                .padding(.leading, -Theme.spacing2)

            Text(parts.unit)
                .font(Theme.fontTitle)
                .foregroundStyle(Theme.textTertiary(for: contrast))
                .padding(.leading, Theme.spacing6)

            descriptionGroup
                .padding(.leading, Theme.spacing12)
        }
    }

    /// 眉题 + 数量口径（+ 上次结果微徽章）：三者在同一基线连读，中点两侧等距。
    private var descriptionGroup: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.spacing4) {
            Text(plan.resultsHeroTitle)
                .font(Theme.fontBodyMedium)
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)

            if let scopeBadge = plan.resultsScopeBadge {
                Text(Plan.resultsMetaSeparator)
                    .font(Theme.fontBody)
                    .foregroundStyle(Theme.textTertiary(for: contrast))

                Text(scopeBadge)
                    .font(Theme.fontBody)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                    .monospacedDigit()
                    .lineLimit(1)
            }

            if isShowingStaleFromFailure {
                Text("上次扫描结果")
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.caution)
                    .padding(.horizontal, Theme.spacing6)
                    .padding(.vertical, Theme.spacing2)
                    .background(Theme.caution.opacity(Theme.tintFillOpacity))
                    .clipShape(RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous))
                    .fixedSize()
            }
        }
    }

    /// 右侧只保留重扫：主行动按钮留给后续改版，这里不与左侧读数抢视觉重心。
    private var rescanButton: some View {
        Button(action: onRescan) {
            HStack(spacing: Theme.spacing6) {
                Image(systemName: "arrow.clockwise")
                    .font(Theme.fontInlineIcon)

                Text("重新扫描")
                    .font(Theme.fontCaption)
            }
        }
        .buttonStyle(CapsuleSecondaryButtonStyle())
        .help("重新扫描 (⌘R)")
        .accessibilityLabel("重新扫描")
    }

    /// 双行摘要合成一句话念给 VoiceOver：先体积，再遍历口径。
    private func accessibilitySummary(parts: (value: String, unit: String)) -> String {
        var summary = "\(plan.resultsHeroTitle) \(parts.value) \(parts.unit)"
        if let scopeBadge = plan.resultsScopeBadge {
            summary += "，\(scopeBadge)"
        }
        summary += "，\(plan.resultsMetaCaption)"
        guard isShowingStaleFromFailure else { return summary }
        return "\(summary)，上次扫描结果"
    }
}
