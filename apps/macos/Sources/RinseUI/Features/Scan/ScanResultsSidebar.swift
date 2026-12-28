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
        guard totalBytes > 0 else { return [] }
        let shares = segments.map { Double($0.bytes) / Double(totalBytes) }
        return SegmentedBarLayout.segments(
            shares: shares,
            totalWidth: totalWidth,
            minWidth: Self.minSegmentWidth,
            gap: Theme.spacingSegmentGap
        ).map { rect in
            (segments[rect.index], rect.minX, rect.width)
        }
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
    fileprivate static let rowCornerRadius: CGFloat = Theme.radiusRow
    private static let rowHeight = ScanStageMetrics.railRowHeight
    private static let menuPadding: CGFloat = Theme.spacing8
    private static let rowSpacing = ScanStageMetrics.railRowSpacing

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hoveredRowKey: String?

    let tab: ScanResultTab
    let summaries: [ScanDomainSummary]
    let totalBytes: UInt64
    let totalCount: Int
    let selectedCategory: ScanResultCategory?
    var width: CGFloat = Self.width
    /// 三栏收窄时改用分类短名，避免左栏文字出现省略号。
    var usesCompactLabels = false
    var supplementingDomain: ScanDomain? = nil
    let onSelect: (ScanResultCategory?) -> Void

    private var selectedRowIndex: Int {
        guard let selectedCategory,
            let index = summaries.firstIndex(where: { $0.category == selectedCategory })
        else {
            return 0
        }
        return index + 1
    }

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

    private var isSelectedUnscanned: Bool {
        guard let selectedCategory else { return false }
        guard let summary = summaries.first(where: { $0.category == selectedCategory }) else {
            return false
        }
        return !summary.isIncludedInScan
    }

    private var footerCount: Int {
        if let selectedCategory {
            return summaries.first(where: { $0.category == selectedCategory })?.count ?? 0
        }
        return totalCount
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: Self.rowSpacing) {
                    ScanRailOptionRow(
                        icon: "square.grid.2x2",
                        title: "全部",
                        valueText: allValueText,
                        isSelected: selectedCategory == nil,
                        isHovered: hoveredRowKey == "all" && selectedCategory != nil,
                        isMuted: false,
                        onHoverChanged: { hoveredRowKey.updateHover("all", isHovered: $0) },
                        onSelect: { onSelect(nil) }
                    )

                    ForEach(summaries) { summary in
                        let isSelected = selectedCategory == summary.category
                        ScanRailOptionRow(
                            icon: summary.category.icon,
                            title: usesCompactLabels ? summary.category.shortLabel : summary.category.title,
                            valueText: metricText(for: summary),
                            isSelected: isSelected,
                            isHovered: hoveredRowKey == summary.id && !isSelected,
                            isMuted: summary.count == 0 && !summary.isIncludedInScan,
                            onHoverChanged: { hoveredRowKey.updateHover(summary.id, isHovered: $0) },
                            onSelect: { onSelect(summary.category) }
                        )
                    }
                }
                .background(alignment: .top) {
                    RoundedRectangle(cornerRadius: Self.rowCornerRadius, style: .continuous)
                        .fill(Theme.railSelectedFill)
                        .frame(height: Self.rowHeight)
                        .offset(y: CGFloat(selectedRowIndex) * (Self.rowHeight + Self.rowSpacing))
                }
                .animation(reduceMotion ? nil : Theme.navSpring, value: selectedRowIndex)
            }
            .scrollIndicators(.never)
            .padding(Self.menuPadding)
            .onReliableHover { inside in
                if !inside { hoveredRowKey = nil }
            }
            .onChange(of: tab) { _, _ in hoveredRowKey = nil }
            .onChange(of: selectedCategory) { _, _ in hoveredRowKey = nil }

            Spacer(minLength: 0)

            if !isSelectedUnscanned {
                railFooter
            }
        }
        .frame(width: width)
        .frame(maxHeight: .infinity)
        .cardChrome()
    }

    private var allValueText: String {
        if tab == .skipped {
            return "\(DisplayFormat.groupedCount(UInt64(totalCount))) 项"
        }
        return DisplayFormat.byteCount(totalBytes)
    }

    private var railFooter: some View {
        RailFooter(
            title: footerTitle,
            countText: "\(DisplayFormat.groupedCount(UInt64(footerCount))) 项"
        )
    }

    private func metricText(for summary: ScanDomainSummary) -> String {
        if case .domain(let domain) = summary.category, supplementingDomain == domain {
            return "扫描中…"
        }
        if summary.count == 0 && !summary.isIncludedInScan {
            return "+ 扫描"
        }
        if tab == .skipped {
            return "\(DisplayFormat.groupedCount(UInt64(summary.count))) 项"
        }
        if summary.bytes > 0 {
            return DisplayFormat.byteCount(summary.bytes)
        }
        return summary.isIncludedInScan ? "0 B" : "+ 扫描"
    }
}

private struct ScanRailOptionRow: View {
    private static let iconSize: CGFloat = 16
    private static let contentSpacing = ScanStageMetrics.railRowContentSpacing
    private static let paddingH: CGFloat = Theme.spacing12

    @Environment(\.colorSchemeContrast) private var contrast

    let icon: String
    let title: String
    let valueText: String
    let isSelected: Bool
    let isHovered: Bool
    let isMuted: Bool
    let onHoverChanged: (Bool) -> Void
    let onSelect: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ScanDomainRail.rowCornerRadius, style: .continuous)

        Button(action: onSelect) {
            HStack(spacing: Self.contentSpacing) {
                Image(systemName: icon)
                    .font(Theme.fontBodyMedium)
                    .foregroundStyle(isSelected ? Theme.accent : Theme.textTertiary(for: contrast))
                    .frame(width: Self.iconSize, height: Self.iconSize)

                Text(title)
                    .font(isSelected ? Theme.fontBodyMedium : Theme.fontBody)
                    .foregroundStyle(
                        isSelected ? Theme.accent : (isMuted ? Theme.textSecondary : Theme.textPrimary)
                    )
                    .lineLimit(1)

                Spacer(minLength: Theme.spacing4)

                Text(valueText)
                    .font(isMuted ? Theme.fontMicro : Theme.fontCaption)
                    .foregroundStyle(valueForeground)
                    .monospacedDigit()
                    .fixedSize()
            }
            .padding(.horizontal, Self.paddingH)
            .frame(height: ScanStageMetrics.railRowHeight)
            .listRowBackground(isHovered: isHovered, cornerRadius: ScanDomainRail.rowCornerRadius)
            .contentShape(shape)
        }
        .buttonStyle(PressedOpacityButtonStyle())
        .onReliableHover(perform: onHoverChanged)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var valueForeground: Color {
        if isSelected || isMuted {
            return Theme.accent
        }
        return Theme.textSecondary
    }
}
