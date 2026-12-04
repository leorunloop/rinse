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
    /// 确认弹层是否可见。
    @State private var isConfirmingClean = false

    let scan: CompletedScan
    let isShowingStaleFromFailure: Bool
    /// 已清理的发现 id（由 `AppModel` 持有，跨页面切换后仍保留）。
    let cleanedFindingIDs: Set<String>
    let cleanPhase: AppModel.CleanPhase
    /// 最近一次成功清理的报告：执行期间仍保留，让撤销入口不消失。
    let lastBatch: ApplyReport?
    let onRescan: () -> Void
    let onApply: (_ scopeLabel: String, _ items: [ApplyItem]) -> Void
    let onRollback: () -> Void
    let onDismissResult: () -> Void

    init(
        scan: CompletedScan,
        isShowingStaleFromFailure: Bool,
        cleanedFindingIDs: Set<String>,
        cleanPhase: AppModel.CleanPhase,
        lastBatch: ApplyReport?,
        onRescan: @escaping () -> Void,
        onApply: @escaping (_ scopeLabel: String, _ items: [ApplyItem]) -> Void,
        onRollback: @escaping () -> Void,
        onDismissResult: @escaping () -> Void
    ) {
        var query = ScanResultQuery(
            checkedFindingIDs: ScanResultQuery.checkedIDsByDefault(for: scan),
            cleanedFindingIDs: cleanedFindingIDs
        )
        query.reconcile(with: scan)
        self._query = State(initialValue: query)
        self._snapshot = State(initialValue: query.snapshot(for: scan))
        self.scan = scan
        self.isShowingStaleFromFailure = isShowingStaleFromFailure
        self.cleanedFindingIDs = cleanedFindingIDs
        self.cleanPhase = cleanPhase
        self.lastBatch = lastBatch
        self.onRescan = onRescan
        self.onApply = onApply
        self.onRollback = onRollback
        self.onDismissResult = onDismissResult
    }

    /// 清理是否正在进行：期间锁住勾选、重扫与撤销，防止并发重入。
    private var isCleaning: Bool {
        switch cleanPhase {
        case .applying, .rollingBack: return true
        default: return false
        }
    }

    var body: some View {
        // 紧凑摘要头收窄后，顶部区与下方双栏工作台之间也收紧一档，把省下的高度还给列表。
        VStack(alignment: .leading, spacing: Theme.spacing12) {
            ScanSummaryHero(
                plan: scan.plan,
                segments: snapshot.compositionSegments,
                selectedCategory: query.selectedCategory,
                isShowingStaleFromFailure: isShowingStaleFromFailure,
                pendingCount: snapshot.pendingCount,
                pendingBytes: snapshot.pendingBytes,
                isDefaultSelection: query.checkedFindingIDs == ScanResultQuery.checkedIDsByDefault(for: scan),
                isCleaning: isCleaning,
                onSelectCategory: { category in
                    selectCategory(category)
                },
                onRescan: onRescan,
                onClean: { isConfirmingClean = true }
            )

            if showsResultBanner {
                ScanApplyResultBanner(
                    report: appliedReport,
                    rollback: rolledBackReport,
                    failure: cleanFailure,
                    isBusy: isCleaning,
                    onRollback: onRollback,
                    onOpenTrash: openTrash,
                    onRescan: onRescan,
                    onDismiss: onDismissResult
                )
            }

            workbench
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: scan) { _, newScan in
            query.reconcile(with: newScan)
            rebuildSnapshot(for: newScan)
        }
        .onChange(of: cleanedFindingIDs) { _, newIDs in
            // 清理或撤销后，列表要立刻反映「已移入废纸篓」的置灰与勾选禁用。
            query.cleanedFindingIDs = newIDs
            query.checkedFindingIDs.subtract(newIDs)
            rebuildSnapshot()
        }
        .sheet(isPresented: $isConfirmingClean) {
            ScanApplyConfirmSheet(
                items: snapshot.pendingItems,
                selectedCategory: query.selectedCategory,
                onConfirm: {
                    onApply(scan.plan.resultsHeroTitle.isEmpty ? "全部" : scopeLabel, snapshot.pendingItems)
                }
            )
        }
        .enableInjection()
    }

    /// 结果条在「有结果可讲」或「正在执行但上一批还可撤销」时出现。
    ///
    /// 执行期间保持可见是刻意的：整条消失会让用户以为结果丢了，
    /// 而按钮置灰才能表达「现在不能点，但这件事还在」。
    private var showsResultBanner: Bool {
        switch cleanPhase {
        case .applied, .rolledBack, .failed: return true
        case .applying, .rollingBack: return lastBatch != nil
        case .idle: return false
        }
    }

    /// 展示用的报告：正在执行时用上一次成功的那批，保证撤销入口不消失。
    private var appliedReport: ApplyReport? {
        switch cleanPhase {
        case .applied(let report): return report
        case .applying, .rollingBack: return lastBatch
        case .rolledBack, .failed, .idle: return nil
        }
    }

    private var rolledBackReport: RollbackReport? {
        if case .rolledBack(let report) = cleanPhase { return report }
        return nil
    }

    private var cleanFailure: String? {
        if case .failed(let reason) = cleanPhase { return reason }
        return nil
    }

    /// 确认卡的默认作用域名。
    private var scopeLabel: String {
        query.selectedCategory?.title ?? "全部"
    }

    /// 打开系统废纸篓。
    ///
    /// 用 `NSWorkspace` 的废纸篓语义，而不是自己拼 `scan.home/.Trash`：
    /// 清理走的是系统 `trashItem`，东西落在**当前用户**的废纸篓里，与扫描根无关
    /// （`RINSE_HOME` 指向测试夹具时两者并不是同一个目录）。
    private func openTrash() {
        guard let trash = FileManager.default.urls(for: .trashDirectory, in: .userDomainMask).first
        else {
            return
        }
        NSWorkspace.shared.open(trash)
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
                            showsCheckbox: canCheckRows,
                            isChecked: row.isChecked,
                            isCleaned: row.isCleaned,
                            onToggleCheck: { toggleCheck(row.finding.id) },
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

    // MARK: 勾选

    /// 只有「建议清理」与「全部发现」两列可勾选；已过滤列表没有清理意义。
    private var canCheckRows: Bool {
        query.tab != .skipped && !isCleaning
    }

    /// 表头「全选安全项 / 取消全选」：只动 `Safe`，谨慎项永远要用户自己点。
    func toggleAllSafeChecks() {
        let shouldCheck = !snapshot.allSafeAreChecked
        applyCheckChange { $0.setAllSafeChecked(shouldCheck, in: scan) }
    }

    private func toggleCheck(_ findingID: String) {
        applyCheckChange { $0.toggleCheck(findingID) }
    }

    private func applyCheckChange(_ change: (inout ScanResultQuery) -> Void) {
        if reduceMotion {
            change(&query)
            rebuildSnapshot()
        } else {
            withAnimation(.easeOut(duration: Theme.transitionDuration)) {
                change(&query)
                rebuildSnapshot()
            }
        }
    }
}
