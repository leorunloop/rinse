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
    /// 清理结果页是否接管整页。状态由 `ScanView` 持有，顶栏标题与返回路由要跟着它切换。
    @Binding var showsResultPage: Bool
    /// 清理动效的起算时间：让水线舞台从点击清理那一刻开始流动。
    @State private var cleaningStartedAt = Date()
    /// 动效至少完整露出的时长，避免「点完瞬间就跳结果页」。
    private static let minimumCleanStageSeconds: TimeInterval = 0.8
    @State private var holdsCleanStage = false
    @State private var cleanStageHoldTask: Task<Void, Never>?
    @State private var cleaningItemCount = 0
    @State private var cleaningBytes: UInt64 = 0
    @State private var hoveredRowID: String?

    let scan: CompletedScan
    let isShowingStaleFromFailure: Bool
    /// 已清理的发现 id（由 `AppModel` 持有，跨页面切换后仍保留）。
    let cleanedFindingIDs: Set<String>
    let cleanPhase: AppModel.CleanPhase
    /// 最近一次成功清理的报告：执行期间仍保留，让撤销入口不消失。
    let lastBatch: ApplyReport?
    /// 最近一次清理后的离线复核建议。
    let lastReview: ApplyReviewAdvice?
    let onRescan: () -> Void
    /// 把路径加入全局排除列表。
    let onExclude: (String) -> Void
    let onApply: (_ scopeLabel: String, _ items: [ApplyItem]) -> Void
    let onRollback: () -> Void
    let onDismissResult: () -> Void

    init(
        scan: CompletedScan,
        isShowingStaleFromFailure: Bool,
        cleanedFindingIDs: Set<String>,
        cleanPhase: AppModel.CleanPhase,
        lastBatch: ApplyReport?,
        lastReview: ApplyReviewAdvice?,
        showsResultPage: Binding<Bool>,
        onRescan: @escaping () -> Void,
        onExclude: @escaping (String) -> Void,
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
        self.lastReview = lastReview
        self._showsResultPage = showsResultPage
        self.onRescan = onRescan
        self.onExclude = onExclude
        self.onApply = onApply
        self.onRollback = onRollback
        self.onDismissResult = onDismissResult
    }

    /// 正在把文件移入废纸篓：整页交给清理动效舞台。
    private var isApplying: Bool {
        if case .applying = cleanPhase { return true }
        return false
    }

    /// 清理是否正在进行：期间锁住勾选、重扫与撤销，防止并发重入。
    private var isCleaning: Bool {
        switch cleanPhase {
        case .applying, .rollingBack: return true
        default: return false
        }
    }

    var body: some View {
        Group {
            if isApplying || holdsCleanStage {
                ScanCleanProgressView(
                    itemCount: cleaningItemCount,
                    bytes: cleaningBytes,
                    startedAt: cleaningStartedAt
                )
                .transition(.opacity)
            } else if showsResultPage, let report = appliedReport {
                ScanApplyResultPage(
                    report: report,
                    review: lastReview,
                    home: scan.home,
                    onRetry: retrySkippedItems,
                    onRollback: onRollback,
                    onOpenTrash: openTrash,
                    onDone: { showsResultPage = false }
                )
                .transition(.opacity)
            } else {
                scanPage
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration), value: isApplying)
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
        .onChange(of: cleanPhase) { _, phase in
            cleanStageHoldTask?.cancel()
            cleanStageHoldTask = nil

            // 清理一开始就切入水线舞台，让用户看到「正在移入废纸篓」而不是一个静止页面。
            if case .applying = phase {
                cleaningStartedAt = Date()
                cleaningItemCount = snapshot.pendingItems.count
                cleaningBytes = snapshot.pendingItems.reduce(UInt64(0)) {
                    $0.saturatingAdding($1.bytes)
                }
                holdsCleanStage = true
                showsResultPage = false
                return
            }

            // 只要这批留下了结果（移出了文件，或至少有一条被拦下），就进入结果页。
            // 「一项都没移出」同样需要解释，不能把用户直接丢回扫描页看横幅。
            if case .applied(let report) = phase,
                report.trashedCount > 0 || report.skippedCount + report.failedCount > 0
            {
                let remaining =
                    Self.minimumCleanStageSeconds
                    - Date().timeIntervalSince(cleaningStartedAt)
                if holdsCleanStage, remaining > 0 {
                    // 清理很快时也把动效完整露出，再切结果页。
                    cleanStageHoldTask = Task { @MainActor in
                        try? await Task.sleep(for: .seconds(remaining))
                        guard !Task.isCancelled else { return }
                        holdsCleanStage = false
                        showsResultPage = true
                    }
                } else {
                    holdsCleanStage = false
                    showsResultPage = true
                }
            } else {
                holdsCleanStage = false
                showsResultPage = false
            }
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
        .onDisappear {
            cleanStageHoldTask?.cancel()
        }
    }

    /// 扫描工作台本体。清理结束后由 ``ScanApplyResultPage`` 整页接管。
    private var scanPage: some View {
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
                    onDismiss: onDismissResult
                )
            }

            workbench
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// 结果条在「有结果可讲」或「正在执行但上一批还可撤销」时出现。
    ///
    /// 执行期间保持可见是刻意的：整条消失会让用户以为结果丢了，
    /// 而按钮置灰才能表达「现在不能点，但这件事还在」。
    private var showsResultBanner: Bool {
        switch cleanPhase {
        // 空结果已经有独立结果页解释过，回到列表时不再挂一条同义横幅。
        case .applied(let report): return report.trashedCount > 0
        case .rolledBack, .failed: return true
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

    /// 直接重试本批未移出的条目。
    ///
    /// 风险等级从扫描计划里按 `finding_id` 取回：`ApplyOutcome` 只带结果，不带请求端的风险；
    /// 找不到时退回 `safe`（内核仍会独立复核，不会因为这里的默认值放宽限制）。
    private func retrySkippedItems() {
        guard let report = appliedReport else { return }
        let risks = Dictionary(uniqueKeysWithValues: scan.plan.findings.map { ($0.id, $0.risk) })
        let items = report.problemOutcomes.map { outcome in
            ApplyItem(
                findingID: outcome.findingID,
                path: outcome.path,
                bytes: outcome.bytes,
                risk: risks[outcome.findingID] ?? .safe
            )
        }
        guard !items.isEmpty else { return }
        showsResultPage = false
        onApply(scopeLabel, items)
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
        HStack(alignment: .top, spacing: Theme.cardGap) {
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
            if query.tab == .skipped { skippedContent } else { findingsContent }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.surface)
        .clipShape(shape)
        .overlay(
            shape.strokeBorder(Theme.cardBorder(for: contrast, isHovered: false), lineWidth: Theme.hairlineWidth)
        )
        .shadow(color: Theme.cardShadow, radius: Theme.cardShadowRadius, x: 0, y: Theme.cardShadowY)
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
                            isHovered: hoveredRowID == row.id,
                            onHoverChanged: { setHoveredRow(row.id, $0) },
                            showsCheckbox: canCheckRows,
                            isChecked: row.isChecked,
                            isCleaned: row.isCleaned,
                            onToggleCheck: { toggleCheck(row.finding.id) },
                            onExclude: { onExclude(row.finding.path) },
                            skipReason: row.skipReason,
                            showsHairline: index < rows.count - 1
                        )
                    }
                }
                .padding(.bottom, Theme.spacing8)
            }
            .scrollIndicators(.automatic)
            .onReliableHover { if !$0 { hoveredRowID = nil } }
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
                            isHovered: hoveredRowID == row.id,
                            onHoverChanged: { setHoveredRow(row.id, $0) },
                            showsHairline: index < rows.count - 1
                        )
                    }
                }
                .padding(.bottom, Theme.spacing8)
            }
            .scrollIndicators(.automatic)
            .onReliableHover { if !$0 { hoveredRowID = nil } }
        }
    }

    private func setHoveredRow(_ id: String, _ hovering: Bool) {
        if hovering {
            hoveredRowID = id
        } else if hoveredRowID == id {
            hoveredRowID = nil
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
        hoveredRowID = nil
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
