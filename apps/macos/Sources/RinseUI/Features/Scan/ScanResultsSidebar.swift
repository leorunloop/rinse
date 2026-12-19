import SwiftUI

/// 顶部扫描域构成条与百分比图例：8pt 独立分段（无底槽、无外框）与概览页磁盘水位条拉开区分，
/// 点击分段或图例都能直接定位对应分类。
struct ScanCompositionBar: View {
    private static let barHeight: CGFloat = 8
    private static let minSegmentWidth: CGFloat = 6
    private static let barCornerRadius: CGFloat = Theme.radiusSegment
    private static let mutedOpacity = 0.32
    /// 占比低于此值（百分数）时，四舍五入会显示成 `0.0%`，改用「< 0.1%」诚实表达。
    private static let percentFloor = 0.1

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let segments: [ScanDomainSummary]
    let selectedCategory: ScanResultCategory?
    let onSelect: (ScanResultCategory) -> Void

    private var totalBytes: UInt64 {
        segments.reduce(UInt64(0)) { $0 + $1.bytes }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spacing6) {
            GeometryReader { geometry in
                let rects = segmentRects(totalWidth: geometry.size.width)
                let shape = RoundedRectangle(cornerRadius: Self.barCornerRadius, style: .continuous)

                ZStack(alignment: .leading) {
                    ForEach(Array(rects.enumerated()), id: \.element.summary.id) { _, item in
                        let isDimmed = selectedCategory != nil && selectedCategory != item.summary.category
                        Button {
                            onSelect(item.summary.category)
                        } label: {
                            shape
                                .fill(item.summary.category.color)
                                .frame(width: item.width, height: Self.barHeight)
                                .opacity(isDimmed ? Self.mutedOpacity : 1)
                                .contentShape(shape)
                        }
                        .buttonStyle(.plain)
                        .offset(x: item.minX)
                        .help(segmentHelp(for: item.summary))
                        .accessibilityLabel(segmentHelp(for: item.summary))
                        .accessibilityAddTraits(
                            selectedCategory == item.summary.category ? .isSelected : []
                        )
                    }
                }
                .animation(reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration), value: selectedCategory)
            }
            .frame(height: Self.barHeight)

            legendRow
        }
    }

    private var legendRow: some View {
        HStack(spacing: Theme.spacing12) {
            ForEach(segments) { segment in
                let isSelected = selectedCategory == segment.category
                let isDimmed = selectedCategory != nil && !isSelected

                Button {
                    onSelect(segment.category)
                } label: {
                    HStack(spacing: Theme.spacing4) {
                        StatusDot(color: segment.category.color, diameter: StatusDot.badgeDiameter)
                        Text(segment.category.title)
                            .font(Theme.fontMicro)
                            .foregroundStyle(isSelected ? Theme.textPrimary : Theme.textSecondary)
                            .lineLimit(1)
                        Text(shareText(for: segment))
                            .font(Theme.fontMicro)
                            .foregroundStyle(Theme.textTertiary(for: contrast))
                            .monospacedDigit()
                    }
                    .opacity(isDimmed ? Self.mutedOpacity : 1)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(segmentHelp(for: segment))
                .accessibilityLabel(segmentHelp(for: segment))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
            Spacer(minLength: 0)
        }
    }

    /// 图例读占比而非体积：体积已在左栏逐项列出，这里复读只会挤掉信息量。
    private func shareText(for segment: ScanDomainSummary) -> String {
        guard totalBytes > 0 else { return DisplayFormat.unavailable }
        let share = Double(segment.bytes) / Double(totalBytes) * 100
        if segment.bytes > 0 && share < Self.percentFloor {
            return "< \(DisplayFormat.percent(Self.percentFloor))"
        }
        return DisplayFormat.percent(share)
    }

    private func segmentRects(totalWidth: CGFloat) -> [(summary: ScanDomainSummary, minX: CGFloat, width: CGFloat)] {
        guard totalWidth > 0, !segments.isEmpty, totalBytes > 0 else { return [] }
        let gap = Theme.spacingSegmentGap
        let totalGap = CGFloat(max(0, segments.count - 1)) * gap
        let usableWidth = max(0, totalWidth - totalGap)
        guard usableWidth > 0 else { return [] }

        var widths = segments.map { usableWidth * CGFloat(Double($0.bytes) / Double(totalBytes)) }
        var deficit: CGFloat = 0
        for idx in widths.indices where widths[idx] < Self.minSegmentWidth {
            deficit += Self.minSegmentWidth - widths[idx]
            widths[idx] = Self.minSegmentWidth
        }

        // 小占比段补到最小宽度后，多出来的宽度按各段「可让出的余量」等比例扣回，整条不溢出。
        if deficit > 0 {
            let slack = widths.map { max(0, $0 - Self.minSegmentWidth) }
            let totalSlack = slack.reduce(0, +)
            if totalSlack > 0 {
                let absorb = min(deficit, totalSlack)
                for idx in widths.indices where slack[idx] > 0 {
                    widths[idx] -= absorb * (slack[idx] / totalSlack)
                }
            }
        }

        var result: [(summary: ScanDomainSummary, minX: CGFloat, width: CGFloat)] = []
        var cursor: CGFloat = 0
        for (index, segment) in segments.enumerated() {
            let width = widths[index]
            result.append((segment, cursor, width))
            cursor += width + gap
        }
        return result
    }

    private func segmentHelp(for summary: ScanDomainSummary) -> String {
        let size = DisplayFormat.byteCount(summary.bytes)
        let count = DisplayFormat.groupedCount(UInt64(summary.count))
        return "\(summary.category.title)：\(size)（\(shareText(for: summary)) · \(count) 项）"
    }
}

/// 扫描结果页左侧域导览卡片：与右侧明细卡等高对齐，统一「全部 + 5 域」纯文本单行排版。
struct ScanDomainRail: View {
    static let width: CGFloat = 244
    private static let menuPadding: CGFloat = Theme.spacing8
    private static let rowSpacing = ScanStageMetrics.railRowSpacing
    private static let footerPaddingH: CGFloat = Theme.spacing20
    private static let footerPaddingV = ScanStageMetrics.railFooterPaddingV

    @Environment(\.colorSchemeContrast) private var contrast
    @State private var hoveredKey: String?

    let tab: ScanResultTab
    let summaries: [ScanDomainSummary]
    let totalBytes: UInt64
    let totalCount: Int
    let selectedCategory: ScanResultCategory?
    let onSelect: (ScanResultCategory?) -> Void

    private var footerTitle: String {
        if let selectedCategory {
            return selectedCategory.title
        }
        switch tab {
        case .selected: return "建议清理合计"
        case .all: return "全部扫描域"
        case .skipped: return "已过滤合计"
        }
    }

    private var footerCount: Int {
        if let selectedCategory {
            return summaries.first(where: { $0.category == selectedCategory })?.count ?? 0
        }
        return totalCount
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous)

        VStack(spacing: 0) {
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: Self.rowSpacing) {
                    ScanRailOptionRow(
                        icon: "square.grid.2x2",
                        title: "全部",
                        valueText: allValueText,
                        isSelected: selectedCategory == nil,
                        isHovered: hoveredKey == "__all__",
                        isMuted: false,
                        onHoverChanged: { hovering in
                            if hovering {
                                hoveredKey = "__all__"
                            } else if hoveredKey == "__all__" {
                                hoveredKey = nil
                            }
                        },
                        onSelect: { onSelect(nil) }
                    )

                    ForEach(summaries) { summary in
                        let key = summary.id
                        ScanRailOptionRow(
                            icon: summary.category.icon,
                            title: summary.category.title,
                            valueText: metricText(for: summary),
                            isSelected: selectedCategory == summary.category,
                            isHovered: hoveredKey == key,
                            isMuted: summary.count == 0 && !summary.isIncludedInScan,
                            onHoverChanged: { hovering in
                                if hovering {
                                    hoveredKey = key
                                } else if hoveredKey == key {
                                    hoveredKey = nil
                                }
                            },
                            onSelect: { onSelect(summary.category) }
                        )
                    }
                }
            }
            .scrollIndicators(.never)
            .onReliableHover { inside in
                if !inside { hoveredKey = nil }
            }
            .padding(Self.menuPadding)

            Spacer(minLength: 0)

            railFooter
        }
        .frame(width: Self.width)
        .frame(maxHeight: .infinity)
        .background(Theme.surface)
        .clipShape(shape)
        .overlay(
            shape.strokeBorder(
                Theme.cardBorder(for: contrast, isHovered: false),
                lineWidth: Theme.hairlineWidth
            )
        )
        .shadow(
            color: Theme.cardShadow,
            radius: Theme.cardShadowRadius,
            x: 0,
            y: Theme.cardShadowY
        )
    }

    private var allValueText: String {
        if tab == .skipped {
            return "\(DisplayFormat.groupedCount(UInt64(totalCount))) 项"
        }
        return DisplayFormat.byteCount(totalBytes)
    }

    private var railFooter: some View {
        VStack(spacing: 0) {
            Hairline(color: Theme.borderSubtle)

            HStack(spacing: Theme.spacing8) {
                Text(footerTitle)
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                    .lineLimit(1)

                Spacer(minLength: Theme.spacing4)

                Text("\(DisplayFormat.groupedCount(UInt64(footerCount))) 项")
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                    .monospacedDigit()
            }
            .padding(.horizontal, Self.footerPaddingH)
            .padding(.vertical, Self.footerPaddingV)
        }
    }

    private func metricText(for summary: ScanDomainSummary) -> String {
        if summary.count == 0 && !summary.isIncludedInScan {
            return "未检查"
        }
        if tab == .skipped {
            return "\(DisplayFormat.groupedCount(UInt64(summary.count))) 项"
        }
        if summary.bytes > 0 {
            return DisplayFormat.byteCount(summary.bytes)
        }
        return summary.isIncludedInScan ? "0 B" : "未检查"
    }
}

private struct ScanRailOptionRow: View {
    private static let iconSize: CGFloat = 16
    private static let contentSpacing = ScanStageMetrics.railRowContentSpacing
    private static let paddingH: CGFloat = Theme.spacing12
    private static let paddingV = ScanStageMetrics.railRowPaddingV
    private static let rowCornerRadius: CGFloat = Theme.spacing8
    private static let mutedOpacity = 0.62

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let icon: String
    let title: String
    let valueText: String
    let isSelected: Bool
    let isHovered: Bool
    let isMuted: Bool
    let onHoverChanged: (Bool) -> Void
    let onSelect: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Self.rowCornerRadius, style: .continuous)

        Button(action: onSelect) {
            HStack(spacing: Self.contentSpacing) {
                Image(systemName: icon)
                    .font(Theme.fontBodyMedium)
                    .foregroundStyle(isSelected ? Theme.accent : Theme.textTertiary(for: contrast))
                    .frame(width: Self.iconSize, height: Self.iconSize)

                Text(title)
                    .font(isSelected ? Theme.fontBodyMedium : Theme.fontBody)
                    .foregroundStyle(isSelected ? Theme.accent : Theme.textPrimary)
                    .lineLimit(1)

                Spacer(minLength: Theme.spacing4)

                Text(valueText)
                    .font(isMuted ? Theme.fontMicro : Theme.fontCaption)
                    .foregroundStyle(valueForeground)
                    .monospacedDigit()
                    .fixedSize()
            }
            .padding(.horizontal, Self.paddingH)
            .padding(.vertical, Self.paddingV)
            .background(rowBackground(shape: shape))
            .opacity(isMuted && !isSelected ? Self.mutedOpacity : 1)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onReliableHover(perform: onHoverChanged)
        .animation(reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration), value: isSelected)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var valueForeground: Color {
        if isSelected {
            return Theme.accent
        }
        return isMuted ? Theme.textTertiary(for: contrast) : Theme.textSecondary
    }

    @ViewBuilder
    private func rowBackground(shape: RoundedRectangle) -> some View {
        if isSelected {
            shape.fill(Theme.railSelectedFill)
        } else if isHovered {
            shape.fill(Theme.surfaceRaised.opacity(ScanStageMetrics.hoverRowOpacity))
        } else {
            Color.clear
        }
    }
}
