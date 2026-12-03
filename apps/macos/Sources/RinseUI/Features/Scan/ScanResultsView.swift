import RinseContract
import SwiftUI

/// 扫描完成页：主角可读摘要与构成条 + 左栏陶瓷导览 + 右栏陶瓷精选明细。
///
/// 页面所有派生统计都来自 `snapshot`：它在页面初始化与每次切换视角/分类/排序时重建一次，
/// `body` 与 `ForEach` 只读字段，渲染期不再重算分域统计、跳过映射与逐行归类。
struct ScanResultsView: View {
    private static let toolbarHeight: CGFloat = 46
    private static let subheadHeight: CGFloat = 30
    private static let tabButtonPaddingH: CGFloat = 10
    private static let sortButtonPaddingH: CGFloat = 9
    private static let sortButtonPaddingV: CGFloat = 4

    @Environment(\.colorSchemeContrast) var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObserveInjection private var inject
    @Namespace var tabNamespace

    @State var query: ScanResultQuery
    @State var snapshot: ScanResultsSnapshot

    let scan: CompletedScan
    let isShowingStaleFromFailure: Bool
    let onRescan: () -> Void

    init(scan: CompletedScan, isShowingStaleFromFailure: Bool, onRescan: @escaping () -> Void) {
        let query = ScanResultQuery()
        self._query = State(initialValue: query)
        self._snapshot = State(initialValue: query.snapshot(for: scan))
        self.scan = scan
        self.isShowingStaleFromFailure = isShowingStaleFromFailure
        self.onRescan = onRescan
    }

    var body: some View {
        // 紧凑摘要头收窄后，顶部区与下方双栏工作台之间也收紧一档，把省下的高度还给列表。
        VStack(alignment: .leading, spacing: Theme.spacing12) {
            ScanSummaryHero(
                plan: scan.plan,
                segments: snapshot.compositionSegments,
                selectedCategory: query.selectedCategory,
                isShowingStaleFromFailure: isShowingStaleFromFailure,
                onSelectCategory: { category in
                    selectCategory(category)
                },
                onRescan: onRescan
            )

            workbench
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: scan) { _, newScan in
            query.reconcile(with: newScan)
            rebuildSnapshot(for: newScan)
        }
        .enableInjection()
    }

    private var workbench: some View {
        HStack(alignment: .top, spacing: Theme.spacing16) {
            ScanDomainRail(
                tab: query.tab,
                summaries: snapshot.domainSummaries,
                totalBytes: snapshot.railTotalBytes,
                totalCount: snapshot.railTotalCount,
                selectedCategory: query.selectedCategory,
                onSelect: { category in
                    selectCategory(category)
                }
            )

            detailCard
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var detailCard: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous)

        return VStack(spacing: 0) {
            detailToolbar

            Hairline(color: Theme.borderSubtle)

            tableSubhead

            Hairline(color: Theme.borderSubtle)

            if query.tab == .skipped {
                skippedContent
            } else {
                findingsContent
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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

    @ViewBuilder
    private var findingsContent: some View {
        if snapshot.findingRows.isEmpty {
            emptyState
        } else {
            let showsCategoryTag = (query.selectedCategory == nil)
            let showsSelectionDot = (query.tab == .all)
            let rows = snapshot.findingRows

            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        ScanFindingRow(
                            finding: row.finding,
                            home: scan.home,
                            category: row.category,
                            showsCategoryTag: showsCategoryTag,
                            showsSelectionDot: showsSelectionDot,
                            relativeShare: row.relativeShare,
                            isSelected: row.isSelected,
                            skipReason: row.skipReason,
                            showsHairline: index < rows.count - 1
                        )
                    }
                }
                .padding(.bottom, Theme.spacing8)
            }
            .scrollIndicators(.automatic)
        }
    }

    @ViewBuilder
    private var skippedContent: some View {
        if snapshot.skippedRows.isEmpty {
            emptyState
        } else {
            let showsCategoryTag = (query.selectedCategory == nil)
            let rows = snapshot.skippedRows

            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        ScanSkippedRow(
                            index: index + 1,
                            item: row.item,
                            home: scan.home,
                            showsCategoryTag: showsCategoryTag,
                            relativeShare: row.relativeShare,
                            showsHairline: index < rows.count - 1
                        )
                    }
                }
                .padding(.bottom, Theme.spacing8)
            }
            .scrollIndicators(.automatic)
        }
    }

    private var emptyState: some View {
        ScanResultsEmptyState(
            tab: query.tab,
            selectedCategory: query.selectedCategory,
            scan: scan,
            allCategoryCount: snapshot.allCategoryCountForEmptyState,
            onSwitchTab: { target in
                selectTab(target)
            }
        )
    }

    func selectTab(_ target: ScanResultTab) {
        apply(reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration)) {
            $0.selectTab(target, in: scan)
        }
    }

    func selectCategory(_ category: ScanResultCategory?) {
        apply(reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration)) {
            $0.selectCategory(category, in: scan)
        }
    }

    func selectSort(_ option: ScanResultSort) {
        apply(reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration)) {
            $0.sort = option
        }
    }

    /// 查询状态变更的唯一入口：改状态的同时重建快照，并在需要时套上同一段动效。
    private func apply(_ animation: Animation?, _ change: (inout ScanResultQuery) -> Void) {
        if animation == nil {
            change(&query)
            rebuildSnapshot()
        } else {
            withAnimation(animation) {
                change(&query)
                rebuildSnapshot()
            }
        }
    }

    private func rebuildSnapshot(for scan: CompletedScan? = nil) {
        snapshot = query.snapshot(for: scan ?? self.scan)
    }
}
