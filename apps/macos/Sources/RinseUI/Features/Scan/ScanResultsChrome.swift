import RinseContract
import SwiftUI

/// 结果页明细卡的工具条（三段标签 + 排序）与表头：整块横条只在这里排版。
///
/// 拆出来是为了让 `ScanResultsView` 只留页面骨架与状态，而不是把每条横条都摊在同一个文件里。
extension ScanResultsView {
    enum Layout {
        static let toolbarHeight: CGFloat = 46
        static let subheadHeight: CGFloat = 30
        static let tabButtonPaddingH: CGFloat = 10
        static let sortButtonPaddingH: CGFloat = 9
        static let sortButtonPaddingV: CGFloat = 4
    }

    var isViewingUnscannedDomain: Bool {
        guard let category = query.selectedCategory else { return false }
        return !scan.includes(category)
    }

    var detailCard: some View {
        VStack(spacing: 0) {
            if isViewingUnscannedDomain {
                emptyState
            } else {
                detailToolbar
                Hairline(color: Theme.borderSubtle)
                tableSubhead
                Hairline(color: Theme.borderSubtle)
                if query.tab == .skipped { skippedContent } else { findingsContent }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .cardChrome()
    }

    @ViewBuilder
    var findingsContent: some View {
        if snapshot.findingRows.isEmpty {
            emptyState
        } else {
            ScanFindingsScrollList(
                rows: snapshot.findingRows,
                home: scan.home,
                showsCategoryTag: showsCategoryColumn,
                showsFilteredBadge: query.tab == .all,
                canCheckRows: canCheckRows,
                showsAgeColumn: showsAgeColumn,
                inspectedFindingID: inspectedFindingID,
                adviceByFindingID: advisorResult?.adviceByFindingID,
                deltasByFindingID: scanDelta?.deltasByFindingID,
                resetToken: scanListResetToken,
                onToggleCheck: toggleCheck,
                onExclude: onExclude,
                onInspect: toggleInspectFinding
            )
        }
    }

    @ViewBuilder
    var skippedContent: some View {
        if snapshot.skippedRows.isEmpty {
            emptyState
        } else {
            ScanSkippedScrollList(
                rows: snapshot.skippedRows,
                home: scan.home,
                showsCategoryTag: showsCategoryColumn,
                resetToken: scanListResetToken
            )
        }
    }

    private var scanListResetToken: String {
        "\(scan.plan.generatedAtUnix)-\(query.tab)-\(query.selectedCategory?.id ?? "all")-\(query.sort)"
    }

    var detailToolbar: some View {
        let counts = snapshot.tabCounts
        let tabs: [ScanResultTab] = [.selected, .all, .skipped]
        let compact = isAdvisorInspectorOpen

        return HStack(spacing: compact ? Theme.spacing8 : Theme.spacing12) {
            SegmentedPillControl(
                options: tabs,
                selection: query.tab,
                title: { tab in
                    switch tab {
                    case .selected: "建议清理（\(DisplayFormat.groupedCount(UInt64(counts.selected)))）"
                    case .all: "全部发现（\(DisplayFormat.groupedCount(UInt64(counts.all)))）"
                    case .skipped: "已过滤（\(DisplayFormat.groupedCount(UInt64(counts.skipped)))）"
                    }
                },
                helpText: { tab in
                    switch tab {
                    case .selected: "按安全清理策略自动筛选，计入上方可释放空间"
                    case .all: "当前分类下扫描到的全部项目，含建议清理与规则已过滤项目"
                    case .skipped: "未纳入建议清理的项目及过滤原因"
                    }
                },
                horizontalPadding: compact ? Theme.spacing8 : Layout.tabButtonPaddingH,
                verticalPadding: Theme.spacing4
            ) { tab in
                selectTab(tab)
            }
            .fixedSize(horizontal: true, vertical: false)

            Spacer(minLength: Theme.spacing4)

            if query.tab != .skipped || snapshot.hasSortableSkipped {
                if compact {
                    compactSortMenu
                } else {
                    sortControl
                }
            }
        }
        .padding(.horizontal, Theme.spacing12)
        .frame(height: Layout.toolbarHeight)
    }

    var sortControl: some View {
        HStack(spacing: Theme.spacing2) {
            ForEach(ScanResultSort.allCases, id: \.self) { option in
                ScanChromeSortButton(
                    title: option.label,
                    isSelected: query.sort == option
                ) { selectSort(option) }
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    /// 三栏展开时把排序收进紧凑下拉菜单，防止右侧排序按钮被挤成细条。
    var compactSortMenu: some View {
        Menu {
            ForEach(ScanResultSort.allCases, id: \.self) { option in
                Button {
                    selectSort(option)
                } label: {
                    if query.sort == option {
                        Label(option.label, systemImage: "checkmark")
                    } else {
                        Text(option.label)
                    }
                }
            }
        } label: {
            Image(systemName: "arrow.up.arrow.down")
                .font(Theme.fontMicro)
                .foregroundStyle(Theme.textSecondary)
                .frame(width: Theme.spacing24, height: Theme.spacing24)
                .background(
                    Theme.segmentedTrack,
                    in: RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous)
                )
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("当前排序：\(query.sort.label)")
        .accessibilityLabel("排序方式：\(query.sort.label)")
    }

    var tableSubhead: some View {
        let scopeName = query.selectedCategory?.title ?? "全部"
        let showsCategoryTag = showsCategoryColumn

        return Group {
            if query.tab == .skipped {
                skippedSubhead(scopeName: scopeName, showsCategoryTag: showsCategoryTag)
            } else {
                findingsSubhead(scopeName: scopeName, showsCategoryTag: showsCategoryTag)
            }
        }
        .padding(.horizontal, ScanFindingRow.rowPaddingH)
        .frame(height: Layout.subheadHeight)
        .background(Theme.surfaceSubtle)
    }

    func skippedSubhead(scopeName: String, showsCategoryTag: Bool) -> some View {
        let countText = DisplayFormat.groupedCount(UInt64(snapshot.skippedRows.count))
        let hasStructuredPath = snapshot.skippedRows.contains { $0.item.path != nil }

        return HStack(spacing: ScanFindingRow.columnSpacing) {
            Text("\(scopeName) · 规则已过滤 \(countText) 项")
                .font(Theme.fontMicro)
                .foregroundStyle(Theme.textSecondary)
                .monospacedDigit()
                .lineLimit(1)

            Spacer(minLength: Theme.spacing6)

            if hasStructuredPath {
                if showsCategoryTag {
                    subheadLabel("归属", width: ScanFindingRow.categoryWidth, alignment: .trailing)
                }

                subheadLabel("过滤原因", width: ScanSkippedRow.reasonWidth, alignment: .trailing)
                subheadLabel("体积", width: ScanFindingRow.sizeWidth, alignment: .trailing)

                Color.clear
                    .frame(width: ScanFindingRow.revealWidth, height: 1)
            }
        }
    }

    func findingsSubhead(scopeName: String, showsCategoryTag: Bool) -> some View {
        let countText = DisplayFormat.groupedCount(UInt64(snapshot.findingRows.count))
        let subheadTitle: String =
            if isAdvisorInspectorOpen {
                query.tab == .all ? "共发现 \(countText) 项" : "建议清理 \(countText) 项"
            } else if query.tab == .all {
                "\(scopeName) · 共发现 \(countText) 项（含已过滤）"
            } else {
                "\(scopeName) · 建议清理 \(countText) 项"
            }

        return HStack(spacing: ScanFindingRow.columnSpacing) {
            Text(subheadTitle)
                .font(Theme.fontMicro)
                .foregroundStyle(Theme.textSecondary)
                .monospacedDigit()
                .lineLimit(1)

            // 全选快捷开关：只在真有可勾选的 Safe 项时出现。
            if snapshot.canSelectAllSafe {
                Button(snapshot.allSafeAreChecked ? "取消全选" : "全选安全项") {
                    toggleAllSafeChecks()
                }
                .buttonStyle(AccentLinkButtonStyle(font: Theme.fontMicro))
                .fixedSize(horizontal: true, vertical: false)
                .help(
                    snapshot.allSafeAreChecked
                        ? "取消勾选当前范围内所有安全项"
                        : "勾选当前范围内所有安全项（谨慎项仍需手动勾选）"
                )
            }

            Spacer(minLength: Theme.spacing6)

            if snapshot.hasFindings {
                if showsCategoryTag {
                    subheadLabel("归属", width: ScanFindingRow.categoryWidth, alignment: .trailing)
                }

                subheadLabel("风险", width: RiskChip.width, alignment: .center)
                subheadLabel("体积", width: ScanFindingRow.sizeWidth, alignment: .trailing)
                if showsAgeColumn {
                    subheadLabel("变动", width: ScanFindingRow.ageWidth, alignment: .trailing)
                }

                Color.clear
                    .frame(width: ScanFindingRow.revealWidth, height: 1)
            }
        }
    }

    func subheadLabel(
        _ text: String,
        width: CGFloat,
        alignment: Alignment
    ) -> some View {
        Text(text)
            .font(Theme.fontMicro)
            .foregroundStyle(Theme.textTertiary(for: contrast))
            .frame(width: width, alignment: alignment)
    }
}

private struct ScanChromeSortButton: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous)

        Button(action: action) {
            Text(title)
                .font(Theme.fontMicro)
                .foregroundStyle(
                    isSelected || isHovered ? Theme.textPrimary : Theme.textTertiary(for: contrast)
                )
                .padding(.horizontal, ScanResultsView.Layout.sortButtonPaddingH)
                .padding(.vertical, ScanResultsView.Layout.sortButtonPaddingV)
                .background(
                    isSelected ? Theme.segmentedTrack : (isHovered ? Theme.segmentedHoverFill : Color.clear)
                )
                .clipShape(shape)
                .contentShape(shape)
        }
        .buttonStyle(PressedOpacityButtonStyle())
        .onReliableHover { isHovered = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration), value: isHovered)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// 独立持有悬停态的扫描发现滚动列表，避免鼠标划过时重绘顶层摘要卡、构成条与分类侧栏。
private struct ScanFindingsScrollList: View {
    let rows: [ScanFindingRowItem]
    let home: String
    let showsCategoryTag: Bool
    let showsFilteredBadge: Bool
    let canCheckRows: Bool
    let showsAgeColumn: Bool
    let inspectedFindingID: String?
    let adviceByFindingID: [String: ScanFindingAdvice]?
    let deltasByFindingID: [String: ScanFindingDelta]?
    let resetToken: String
    let onToggleCheck: (String) -> Void
    let onExclude: (String) -> Void
    let onInspect: (String) -> Void

    @State private var hoveredRowID: String?

    var body: some View {
        let lastID = rows.last?.id
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(rows) { row in
                    ScanFindingRow(
                        finding: row.finding,
                        home: home,
                        category: row.category,
                        showsCategoryTag: showsCategoryTag,
                        showsFilteredBadge: showsFilteredBadge,
                        relativeShare: row.relativeShare,
                        isSelected: row.isSelected,
                        showsCheckbox: canCheckRows,
                        isChecked: row.isChecked,
                        isCleaned: row.isCleaned,
                        onToggleCheck: { onToggleCheck(row.finding.id) },
                        onExclude: { onExclude(row.finding.path) },
                        skipReason: row.skipReason,
                        advisorSubtitle: adviceByFindingID?[row.finding.id]?.subtitle,
                        deltaBadge: deltasByFindingID?[row.finding.id]?.badgeText,
                        showsAgeColumn: showsAgeColumn,
                        isInspected: inspectedFindingID == row.finding.id,
                        isHovered: hoveredRowID == row.finding.id,
                        onHoverChanged: { hoveredRowID.updateHover(row.finding.id, isHovered: $0) },
                        onInspect: { onInspect(row.finding.id) },
                        showsHairline: row.id != lastID
                    )
                }
            }
            .padding(.bottom, Theme.spacing8)
            .transaction { $0.animation = nil }
        }
        .scrollIndicators(.automatic)
        .onReliableHover { inside in
            if !inside { hoveredRowID = nil }
        }
        .onChange(of: resetToken) { _, _ in hoveredRowID = nil }
    }
}

/// 独立持有悬停态的已过滤明细滚动列表。
private struct ScanSkippedScrollList: View {
    let rows: [ScanSkippedRowItem]
    let home: String
    let showsCategoryTag: Bool
    let resetToken: String

    @State private var hoveredRowID: String?

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    ScanSkippedRow(
                        index: index + 1,
                        item: row.item,
                        home: home,
                        showsCategoryTag: showsCategoryTag,
                        relativeShare: row.relativeShare,
                        isHovered: hoveredRowID == row.item.id,
                        onHoverChanged: { hoveredRowID.updateHover(row.item.id, isHovered: $0) },
                        showsHairline: index < rows.count - 1
                    )
                }
            }
            .padding(.bottom, Theme.spacing8)
            .transaction { $0.animation = nil }
        }
        .scrollIndicators(.automatic)
        .onReliableHover { inside in
            if !inside { hoveredRowID = nil }
        }
        .onChange(of: resetToken) { _, _ in hoveredRowID = nil }
    }
}
