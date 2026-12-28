import RinseContract
import SwiftUI

/// 组装发往智能顾问的脱敏扫描包：严格对齐当前「建议清理」列表口径，只取按体积倒序的前 20 项。
enum ScanAdvisorPacketBuilder {
    private static let maxItems = 20

    static func make(
        from scan: CompletedScan,
        deltasByFindingID: [String: ScanFindingDelta]? = nil
    ) -> ScanAdvisorPacket {
        let deltaMap = deltasByFindingID ?? ScanDeltaStore.reconcile(scan: scan)?.deltasByFindingID ?? [:]
        let selectedFindings = scan.plan.findings.filter { scan.selectedFindingIDs.contains($0.id) }
        let sourceFindings = selectedFindings.isEmpty ? scan.plan.findings : selectedFindings
        let ordered =
            sourceFindings
            .sorted { $0.bytes > $1.bytes }
            .prefix(maxItems)
        let items = ordered.map { finding in
            let category = ScanDomain.classify(finding, home: scan.home)
            let delta = deltaMap[finding.id].map { Int64(clamping: $0.deltaBytesValue) }
            return ScanAdvisorPacket.Item(
                findingID: finding.id,
                displayPath: DisplayFormat.shortPath(finding.path, home: scan.home),
                category: category.shortLabel,
                risk: finding.risk.rawValue,
                bytes: finding.bytes,
                ageDays: finding.ageDays,
                isDefaultSelected: scan.selectedFindingIDs.contains(finding.id),
                deltaBytes: delta
            )
        }
        let scopedBytes = sourceFindings.reduce(UInt64(0)) { $0.saturatingAdding($1.bytes) }
        return ScanAdvisorPacket(
            totalReclaimableBytes: scopedBytes,
            items: items
        )
    }
}

/// 清理页智能顾问交互扩展：复用 `AdvisorViewModel` 的跨页状态，切去顾问再切回清理结果不丢失。
extension ScanResultsView {
    var inspectedFindingItem: ScanInspectedFinding? {
        guard let id = inspectedFindingID,
            let finding = scan.plan.findings.first(where: { $0.id == id })
        else {
            return nil
        }
        return ScanInspectedFinding(
            finding: finding,
            home: scan.home,
            category: ScanDomain.classify(finding, home: scan.home),
            advice: advisorResult?.adviceByFindingID[finding.id],
            delta: scanDelta?.deltasByFindingID[finding.id]
        )
    }

    var isAdvisorInspectorOpen: Bool {
        if inspectedFindingItem != nil { return true }
        guard let advisor, advisor.scanAdvisorTimestamp == scan.plan.generatedAtUnix else { return false }
        return advisor.isScanAdvisorPanelOpen && advisor.scanAdvisorStripState != nil
    }

    /// 三栏展开时收窄左侧分类栏，为中间文件列表留足横向空间。
    var domainRailWidth: CGFloat {
        isAdvisorInspectorOpen ? 188 : ScanDomainRail.width
    }

    /// 右侧顾问检视栏展开时隐藏「归属」与「变动」列，避免三栏布局下挤窄中间路径名区域。
    var showsCategoryColumn: Bool {
        query.selectedCategory == nil && !isAdvisorInspectorOpen
    }

    var showsAgeColumn: Bool {
        !isAdvisorInspectorOpen
    }

    @ViewBuilder
    var advisorInspectorColumn: some View {
        if isAdvisorInspectorOpen {
            ScanAdvisorStrip(
                state: advisorStripState,
                inspectedFinding: inspectedFindingItem,
                strategies: resolvedAdvisorStrategies,
                activeStrategyID: resolvedActiveStrategyID,
                activeStrategyHint: resolvedActiveStrategyHint,
                savingsEstimate: resolvedSavingsEstimate,
                isAnalyzingSingleFinding: isAnalyzingInspectedFinding,
                singleFindingError: singleFindingDiagnosisError,
                hasConfiguredAdvisor: hasConfiguredAdvisor,
                isCleaning: isCleaning,
                isInspectedFindingCleaned: inspectedFindingItem.map {
                    query.cleanedFindingIDs.contains($0.finding.id)
                } ?? false,
                onSelectStrategy: applyAdvisorStrategy,
                onClearInspection: {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration)) {
                        inspectedFindingID = nil
                    }
                },
                onDeepDiagnoseFinding: diagnoseInspectedFinding,
                onExcludeFinding: { path in
                    inspectedFindingID = nil
                    onExclude(path)
                },
                onCleanFinding: cleanInspectedFinding,
                onAskAboutFinding: askAdvisorAboutFinding,
                onOpenProviders: onOpenAdvisorProviders,
                onContinueInAdvisor: continueInAdvisor,
                onRetry: triggerAdvisorAnalysis,
                onDismiss: dismissAdvisorStrip
            )
            .transition(.move(edge: .trailing).combined(with: .opacity))
        }
    }

    var isAnalyzingInspectedFinding: Bool {
        guard let id = inspectedFindingID else { return false }
        return advisor?.analyzingSingleFindingID == id
    }

    var singleFindingDiagnosisError: String? {
        guard inspectedFindingID != nil else { return nil }
        return advisor?.singleFindingError
    }

    /// 按顾问分级与确定性规则拆解当前已勾选条目的「持久净释放 vs 短期反弹」。
    var resolvedSavingsEstimate: ScanSavingsEstimate {
        let adviceMap = advisorResult?.adviceByFindingID ?? [:]
        var durable: UInt64 = 0
        var rebound: UInt64 = 0
        for item in snapshot.pendingItems {
            if isDurableSavingsItem(item, advice: adviceMap[item.findingID]) {
                durable = durable.saturatingAdding(item.bytes)
            } else {
                rebound = rebound.saturatingAdding(item.bytes)
            }
        }
        return ScanSavingsEstimate(
            totalBytes: durable.saturatingAdding(rebound),
            durableBytes: durable,
            reboundBytes: rebound
        )
    }

    private func isDurableSavingsItem(_ item: ApplyItem, advice: ScanFindingAdvice?) -> Bool {
        if let advice {
            return advice.tier == .zeroSideEffect
        }
        if item.categoryID == ScanDomain.logs.id {
            return true
        }
        let lowerPath = item.path.lowercased()
        return lowerPath.contains("updater")
            || lowerPath.contains("migration")
            || lowerPath.contains("crashreporter")
            || lowerPath.contains("diagnosticreports")
    }

    var advisorStripState: ScanAdvisorStrip.StateKind? {
        guard let advisor, advisor.scanAdvisorTimestamp == scan.plan.generatedAtUnix else { return nil }
        return advisor.scanAdvisorStripState
    }

    var isAnalyzingAdvisor: Bool {
        guard let advisor, advisor.scanAdvisorTimestamp == scan.plan.generatedAtUnix else { return false }
        return advisor.isAnalyzingScanAdvisor
    }

    var hasConfiguredAdvisor: Bool {
        advisor?.hasConfiguredProvider ?? false
    }

    var advisorResult: ScanAdvisorResult? {
        if case .ready(let result) = advisorStripState { return result }
        return nil
    }

    /// 把模型分层映射到当前扫描默认可清理的安全项，确保「全部安全项」与顶部总可释放口径 100% 一致。
    var resolvedAdvisorStrategies: [ScanAdvisorStrategy] {
        guard let result = advisorResult else { return [] }
        let safeFindings = scan.plan.findings.filter {
            $0.risk == .safe
                && scan.selectedFindingIDs.contains($0.id)
                && !query.cleanedFindingIDs.contains($0.id)
        }
        guard !safeFindings.isEmpty else { return [] }

        let zeroItems = safeFindings.filter {
            result.adviceByFindingID[$0.id]?.tier == .zeroSideEffect
        }
        let nonActiveItems = safeFindings.filter {
            let advice = result.adviceByFindingID[$0.id]
            return advice?.tier != .keepActive && !(advice?.subtitle.contains("保留") ?? false)
        }

        var list: [ScanAdvisorStrategy] = []
        if !zeroItems.isEmpty, zeroItems.count < safeFindings.count {
            list.append(
                ScanAdvisorStrategy(
                    id: "zero_side_effect",
                    title: "仅清零副作用",
                    findingIDs: zeroItems.map(\.id),
                    bytes: zeroItems.reduce(UInt64(0)) { $0.saturatingAdding($1.bytes) }
                )
            )
        }
        if !nonActiveItems.isEmpty,
            nonActiveItems.count < safeFindings.count,
            nonActiveItems.count != zeroItems.count
        {
            list.append(
                ScanAdvisorStrategy(
                    id: "keep_active",
                    title: "保留活跃缓存",
                    findingIDs: nonActiveItems.map(\.id),
                    bytes: nonActiveItems.reduce(UInt64(0)) { $0.saturatingAdding($1.bytes) }
                )
            )
        }
        list.append(
            ScanAdvisorStrategy(
                id: "all_safe",
                title: "全部安全项",
                findingIDs: safeFindings.map(\.id),
                bytes: safeFindings.reduce(UInt64(0)) { $0.saturatingAdding($1.bytes) }
            )
        )
        return list
    }

    /// 自动识别当前勾选集合命中的策略项，无需用户先点一次就能看出当前处于哪一档。
    var resolvedActiveStrategyID: String? {
        if let activeStrategyID { return activeStrategyID }
        let current = query.checkedFindingIDs.subtracting(query.cleanedFindingIDs)
        return resolvedAdvisorStrategies.first { Set($0.findingIDs) == current }?.id
    }

    var resolvedActiveStrategyHint: String? {
        guard let activeID = resolvedActiveStrategyID,
            let allSafe = resolvedAdvisorStrategies.first(where: { $0.id == "all_safe" })
        else {
            return nil
        }
        switch activeID {
        case "zero_side_effect":
            return "仅勾选更新包与旧迁移等零副作用残留，删后不重建。"
        case "keep_active":
            let keepStrategy = resolvedAdvisorStrategies.first { $0.id == "keep_active" }
            let skipped = max(0, allSafe.findingIDs.count - (keepStrategy?.findingIDs.count ?? 0))
            return skipped > 0
                ? "已跳过 \(skipped) 项近期活跃缓存，避免重新下载依赖。"
                : "已跳过近期活跃缓存，避免重新下载依赖。"
        case "all_safe":
            return "已勾选全部 \(allSafe.findingIDs.count) 项安全缓存，释放空间最大。"
        default:
            return nil
        }
    }

    func toggleInspectFinding(_ findingID: String) {
        advisor?.singleFindingError = nil
        withAnimation(reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration)) {
            inspectedFindingID = (inspectedFindingID == findingID) ? nil : findingID
        }
    }

    func diagnoseInspectedFinding(_ item: ScanInspectedFinding) {
        advisor?.startSingleFindingDiagnosis(item.finding, scan: scan, category: item.category)
    }

    func cleanInspectedFinding(_ item: ScanInspectedFinding) {
        guard !isCleaning, !query.cleanedFindingIDs.contains(item.finding.id) else { return }
        let applyItem = ApplyItem(
            findingID: item.finding.id,
            path: item.finding.path,
            bytes: item.finding.bytes,
            risk: item.finding.risk,
            categoryID: item.category.id
        )
        let shortPath = DisplayFormat.shortPath(item.finding.path, home: item.home)
        onApply(shortPath, [applyItem])
    }

    func handleAdvisorButtonTap() {
        withAnimation(reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration)) {
            inspectedFindingID = nil
            advisor?.toggleScanAdvisorAnalysis(
                for: scan,
                deltasByFindingID: scanDelta?.deltasByFindingID
            )
        }
    }

    func triggerAdvisorAnalysis() {
        inspectedFindingID = nil
        advisor?.startScanAdvisorAnalysis(
            for: scan,
            deltasByFindingID: scanDelta?.deltasByFindingID
        )
    }

    /// 顾问分析刚完成时自动应用推荐策略（优先「保留活跃缓存」），让右侧策略高亮与中间勾选实时联动。
    func applyRecommendedAdvisorStrategyIfNeeded() {
        guard
            let recommended = resolvedAdvisorStrategies.first(where: { $0.id == "keep_active" })
                ?? resolvedAdvisorStrategies.first
        else {
            return
        }
        applyAdvisorStrategy(recommended)
    }

    func applyAdvisorStrategy(_ strategy: ScanAdvisorStrategy) {
        activeStrategyID = strategy.id
        let targetIDs = Set(strategy.findingIDs).subtracting(query.cleanedFindingIDs)
        applyCheckChange { $0.checkedFindingIDs = targetIDs }
    }

    func continueInAdvisor() {
        let total = DisplayFormat.byteCount(scan.plan.reclaimableBytes)
        let prompt = "请结合我刚完成的清理扫描（共可释放约 \(total)），深入分析哪些缓存可安全清理、哪些建议保留。"
        onContinueInAdvisor(prompt)
    }

    func askAdvisorAboutFinding(_ item: ScanInspectedFinding) {
        let shortPath = DisplayFormat.shortPath(item.finding.path, home: item.home)
        let size = DisplayFormat.byteCount(item.finding.bytes)
        let age = DisplayFormat.age(days: item.finding.ageDays)
        let prompt = "帮我详细评估这一项缓存是否值得清理：\(shortPath)（\(item.category.title)，\(size)，最近变动：\(age)），删后有什么影响？"
        onContinueInAdvisor(prompt)
    }

    func syncScanAdvisorAndDelta(for targetScan: CompletedScan, resetSelection: Bool = false) {
        if resetSelection {
            activeStrategyID = nil
            inspectedFindingID = nil
            hoveredRowID = nil
        }
        if let precomputed = targetScan.precomputed {
            if scanDelta != precomputed.delta {
                scanDelta = precomputed.delta
            }
        } else {
            let scanToReconcile = targetScan
            Task {
                let delta = await Task.detached(priority: .utility) {
                    ScanDeltaStore.reconcile(scan: scanToReconcile)
                }.value
                if scan.plan.generatedAtUnix == scanToReconcile.plan.generatedAtUnix {
                    scanDelta = delta
                }
            }
        }
        advisor?.syncScanAdvisor(for: targetScan.plan.generatedAtUnix)
    }

    func handleScanChange(from oldScan: CompletedScan, to newScan: CompletedScan) {
        let isDomainSupplement =
            oldScan.plan.generatedAtUnix == newScan.plan.generatedAtUnix
            && oldScan.supplementedDomains != newScan.supplementedDomains
        if isDomainSupplement {
            let addedDomains = newScan.supplementedDomains.subtracting(oldScan.supplementedDomains)
            let newlyCheckedIDs = newScan.plan.findings
                .filter { finding in
                    guard case .domain(let domain) = ScanDomain.classify(finding, home: newScan.home),
                        addedDomains.contains(domain)
                    else {
                        return false
                    }
                    return finding.risk == .safe
                        && newScan.selectedFindingIDs.contains(finding.id)
                }
                .map(\.id)
            query.checkedFindingIDs.formUnion(newlyCheckedIDs)
            rebuildSnapshot(for: newScan)
            return
        }
        syncScanAdvisorAndDelta(for: newScan, resetSelection: true)
        query.reconcile(with: newScan)
        rebuildSnapshot(for: newScan)
    }

    var emptyState: some View {
        ScanResultsEmptyState(
            tab: query.tab,
            selectedCategory: query.selectedCategory,
            scan: scan,
            allCategoryCount: snapshot.allCategoryCountForEmptyState,
            supplementingDomain: supplementingDomain,
            supplementScanError: supplementScanError,
            isBusy: isCleaning,
            onSwitchTab: selectTab,
            onScanDomain: onScanDomain
        )
    }

    func dismissAdvisorStrip() {
        withAnimation(reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration)) {
            inspectedFindingID = nil
            advisor?.dismissScanAdvisor()
        }
    }
}
