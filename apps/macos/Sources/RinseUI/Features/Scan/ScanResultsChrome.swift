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

    var detailToolbar: some View {
        let counts = snapshot.tabCounts
        let tabs: [ScanResultTab] = [.selected, .all, .skipped]

        return HStack(spacing: Theme.spacing12) {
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
                horizontalPadding: Layout.tabButtonPaddingH,
                verticalPadding: Theme.spacing4
            ) { tab in
                selectTab(tab)
            }

            Spacer(minLength: Theme.spacing8)

            if query.tab != .skipped || snapshot.hasSortableSkipped {
                sortControl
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
    }

    var tableSubhead: some View {
        let scopeName = query.selectedCategory?.title ?? "全部"
        let showsCategoryTag = (query.selectedCategory == nil)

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
        let subheadTitle =
            query.tab == .all
            ? "\(scopeName) · 共发现 \(countText) 项（含已过滤）"
            : "\(scopeName) · 建议清理 \(countText) 项"

        return HStack(spacing: ScanFindingRow.columnSpacing) {
            Text(subheadTitle)
                .font(Theme.fontMicro)
                .foregroundStyle(Theme.textSecondary)
                .monospacedDigit()

            // 全选快捷开关：只在真有可勾选的 Safe 项时出现，避免占位却点不动。
            if snapshot.canSelectAllSafe {
                Button(snapshot.allSafeAreChecked ? "取消全选" : "全选安全项") {
                    toggleAllSafeChecks()
                }
                .buttonStyle(AccentLinkButtonStyle(font: Theme.fontMicro))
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
                subheadLabel("变动", width: ScanFindingRow.ageWidth, alignment: .trailing)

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
