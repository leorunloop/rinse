import RinseContract
import SwiftUI

/// 扫描完成页：主角可读摘要与构成条 + 左栏陶瓷导览 + 右栏陶瓷精选明细。
///
/// 页面所有派生统计都来自 `snapshot`：它在页面初始化与每次切换视角/分类/排序时重建一次，
/// `body` 与 `ForEach` 只读字段，渲染期不再重算分域统计、跳过映射与逐行归类。
struct ScanResultsView: View {

    @Environment(\.colorSchemeContrast) var contrast
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @ObserveInjection private var inject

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
    @State var activeStrategyID: String?
    @State var inspectedFindingID: String?
    @State var scanDelta: ScanDeltaSnapshot?

    let scan: CompletedScan
    let isShowingStaleFromFailure: Bool
    /// 已清理的发现 id（由 `AppModel` 持有，跨页面切换后仍保留）。
    let cleanedFindingIDs: Set<String>
    let cleanPhase: AppModel.CleanPhase
    /// 最近一次成功清理的报告：执行期间仍保留，让撤销入口不消失。
    let lastBatch: ApplyReport?
    /// 最近一次清理后的离线复核建议。
    let lastReview: ApplyReviewAdvice?
    /// 跨页持有的顾问状态机：切去顾问或概览再切回清理时，保留当前扫描的分析结果。
    let advisor: AdvisorViewModel?
    let supplementingDomain: ScanDomain?
    let supplementScanError: String?
    let onOpenAdvisorProviders: () -> Void
    let onContinueInAdvisor: (_ query: String) -> Void
    let onRescan: () -> Void
    let onScanDomain: (ScanDomain) -> Void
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
        advisor: AdvisorViewModel? = nil,
        supplementingDomain: ScanDomain? = nil,
        supplementScanError: String? = nil,
        showsResultPage: Binding<Bool>,
        onOpenAdvisorProviders: @escaping () -> Void = {},
        onContinueInAdvisor: @escaping (_ query: String) -> Void = { _ in },
        onRescan: @escaping () -> Void,
        onScanDomain: @escaping (ScanDomain) -> Void = { _ in },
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
        self.advisor = advisor
        self.supplementingDomain = supplementingDomain
        self.supplementScanError = supplementScanError
        self._showsResultPage = showsResultPage
        self.onOpenAdvisorProviders = onOpenAdvisorProviders
        self.onContinueInAdvisor = onContinueInAdvisor
        self.onRescan = onRescan
        self.onScanDomain = onScanDomain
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
    var isCleaning: Bool {
        switch cleanPhase {
        case .applying, .rollingBack: return true
        default: return false
        }
    }

    private var isShowingResultStage: Bool {
        isApplying || holdsCleanStage || (showsResultPage && appliedReport != nil)
    }

    var body: some View {
        NavigationPushStage(isPushed: isShowingResultStage) {
            scanPage
        } detail: {
            Group {
                if isApplying || holdsCleanStage {
                    ScanCleanProgressView(
                        itemCount: cleaningItemCount,
                        bytes: cleaningBytes,
                        startedAt: cleaningStartedAt
                    )
                    .transition(.opacity)
                } else if let report = appliedReport {
                    ScanApplyResultPage(
                        report: report,
                        review: lastReview,
                        home: scan.home,
                        onRetry: retrySkippedItems,
                        onRollback: onRollback,
                        onOpenTrash: FinderActions.openTrash,
                        onDone: { showsResultPage = false }
                    )
                    .transition(.opacity)
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration), value: isApplying)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { syncScanAdvisorAndDelta(for: scan) }
        .onChange(of: scan) { oldScan, newScan in
            handleScanChange(from: oldScan, to: newScan)
        }
        .onChange(of: advisorResult) { oldResult, newResult in
            if oldResult == nil, newResult != nil {
                applyRecommendedAdvisorStrategyIfNeeded()
            }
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
                savingsEstimate: resolvedSavingsEstimate,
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
                isAnalyzingAdvisor: isAnalyzingAdvisor,
                hasConfiguredAdvisor: hasConfiguredAdvisor,
                onSelectCategory: selectCategory,
                onRescan: onRescan,
                onAdvisorAction: handleAdvisorButtonTap,
                onClean: { isConfirmingClean = true }
            )

            if showsResultBanner {
                ScanApplyResultBanner(
                    report: appliedReport,
                    rollback: rolledBackReport,
                    failure: cleanFailure,
                    isBusy: isCleaning,
                    onRollback: onRollback,
                    onOpenTrash: FinderActions.openTrash,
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

    private func retrySkippedItems() {
        guard let report = appliedReport else { return }
        let risks = Dictionary(uniqueKeysWithValues: scan.plan.findings.map { ($0.id, $0.risk) })
        let items = report.problemOutcomes.map {
            ApplyItem(findingID: $0.findingID, path: $0.path, bytes: $0.bytes, risk: risks[$0.findingID] ?? .safe)
        }
        guard !items.isEmpty else { return }
        showsResultPage = false
        onApply(scopeLabel, items)
    }

    private var workbench: some View {
        HStack(alignment: .top, spacing: Theme.cardGap) {
            ScanDomainRail(
                tab: query.tab,
                summaries: snapshot.domainSummaries,
                totalBytes: snapshot.railTotalBytes,
                totalCount: snapshot.railTotalCount,
                selectedCategory: query.selectedCategory,
                width: domainRailWidth,
                usesCompactLabels: isAdvisorInspectorOpen,
                supplementingDomain: supplementingDomain,
                onSelect: selectCategory
            )

            detailCard

            advisorInspectorColumn
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(
            reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration),
            value: isAdvisorInspectorOpen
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
        if let category, !scan.includes(category) {
            inspectedFindingID = nil
            if case .domain(let domain) = category, !isCleaning, supplementingDomain == nil {
                onScanDomain(domain)
            }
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

    func rebuildSnapshot(for scan: CompletedScan? = nil) {
        snapshot = query.snapshot(for: scan ?? self.scan)
    }

    // MARK: 勾选

    /// 只有「建议清理」与「全部发现」两列可勾选；已过滤列表没有清理意义。
    var canCheckRows: Bool {
        query.tab != .skipped && !isCleaning
    }

    /// 表头「全选安全项 / 取消全选」：只动 `Safe`，谨慎项永远要用户自己点。
    func toggleAllSafeChecks() {
        activeStrategyID = nil
        let shouldCheck = !snapshot.allSafeAreChecked
        applyCheckChange { $0.setAllSafeChecked(shouldCheck, in: scan) }
    }

    func toggleCheck(_ findingID: String) {
        activeStrategyID = nil
        applyCheckChange { $0.toggleCheck(findingID) }
    }

    func applyCheckChange(_ change: (inout ScanResultQuery) -> Void) {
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
