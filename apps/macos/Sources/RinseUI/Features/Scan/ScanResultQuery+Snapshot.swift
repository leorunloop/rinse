import Foundation
import RinseContract

extension ScanResultQuery {
    // MARK: 单次归一化核心

    /// 全模块唯一的归类入口：一次遍历 `plan.findings`，一次关联 `plan.skipped`。
    ///
    /// 对外查询方法与 `snapshot(for:)` 都从这里取数，因此每条 `Finding` 的
    /// `ScanDomain.classify` 至多执行一次，跳过项关联也只有一份实现。
    func analysis(in scan: CompletedScan) -> ScanFindingsAnalysis {
        let classified = scan.plan.findings.map {
            ClassifiedFinding(
                finding: $0,
                category: ScanDomain.classify($0, home: scan.home),
                isSelected: scan.selectedFindingIDs.contains($0.id)
            )
        }
        let skipped = resolveSkipped(notes: scan.plan.skipped, classified: classified, home: scan.home)
        return ScanFindingsAnalysis(
            classified: classified,
            skippedItems: skipped.items,
            reasonByFindingID: skipped.reasonByFindingID
        )
    }

    /// 构建结果页的一次性派生快照：页面上所有统计、两个列表与空态计数都从这里来。
    package func snapshot(for scan: CompletedScan) -> ScanResultsSnapshot {
        let analysis = analysis(in: scan)
        let railItems = railItems(from: analysis)
        let findingRows = findingRows(from: analysis)
        let skippedRows = skippedRows(from: analysis)
        let pending = pendingItems(from: analysis, scan: scan)

        return ScanResultsSnapshot(
            compositionSegments: summarize(
                items: byteItems(analysis.classified.filter(\.isSelected)),
                panel: scan.plan.panel,
                supplementedDomains: scan.supplementedDomains
            ).filter { $0.bytes > 0 },
            domainSummaries: summarize(
                items: railItems,
                panel: scan.plan.panel,
                supplementedDomains: scan.supplementedDomains
            ),
            railTotalBytes: railItems.reduce(UInt64(0)) { $0.saturatingAdding($1.bytes) },
            railTotalCount: railItems.count,
            tabCounts: counts(from: analysis),
            findingRows: findingRows,
            skippedRows: skippedRows,
            allCategoryCountForEmptyState: selectedCategory.map { category in
                analysis.classified.count { $0.category == category }
            } ?? 0,
            hasSortableSkipped: skippedRows.contains { $0.item.finding != nil },
            maxBytes: tab == .skipped
                ? skippedRows.map(\.item.bytes).max() ?? 0
                : findingRows.map(\.finding.bytes).max() ?? 0,
            pendingCount: pending.items.count,
            pendingBytes: pending.items.reduce(UInt64(0)) { $0.saturatingAdding($1.bytes) },
            pendingItems: pending.items,
            canSelectAllSafe: pending.safeInScope > 0,
            allSafeAreChecked: pending.safeInScope > 0 && pending.checkedSafe == pending.safeInScope
        )
    }

    /// 待清理集合：**跟随左栏选中分类**收窄，且只取勾选过、尚未清理的项。
    ///
    /// 返回执行用的 `ApplyItem`，同时给出「本范围内的 Safe 项总数 / 其中已勾选数」，
    /// 供表头全选按钮判断自己该显示「全选」还是「取消全选」。
    private func pendingItems(
        from analysis: ScanFindingsAnalysis, scan: CompletedScan
    ) -> (items: [ApplyItem], safeInScope: Int, checkedSafe: Int) {
        // 基数必须与**当前视角可见的行**一致，而不是全部发现：
        // 「建议清理」只显示 `plan.selected`，若这里拿全量统计，
        // 分母会永远大于分子，表头就卡在「全选安全项」再也不会翻牌。
        let visible: [ClassifiedFinding] =
            switch tab {
            case .selected: analysis.classified.filter(\.isSelected)
            case .all: analysis.classified
            case .skipped: []
            }
        let inScope = visible.filter { item in
            guard let selectedCategory else { return true }
            return item.category == selectedCategory
        }
        // 两侧口径必须一致：都只看「还在、还能勾」的 Safe 项。
        // 已清理的不算进分母，否则全选后分母仍大于分子，按钮永远停在「全选」。
        let safeInScope = inScope.filter {
            $0.finding.risk == .safe && !cleanedFindingIDs.contains($0.finding.id)
        }
        let checkedSafe = safeInScope.filter { checkedFindingIDs.contains($0.finding.id) }.count
        let safeInScopeCount = safeInScope.count

        // 执行顺序沿用当前列表排序，让结果条与用户看到的顺序一致。
        let ordered = sortedFindings(
            inScope.filter { item in
                checkedFindingIDs.contains(item.finding.id)
                    && !cleanedFindingIDs.contains(item.finding.id)
            })
        let items = ordered.map { item in
            ApplyItem(
                findingID: item.finding.id,
                path: item.finding.path,
                bytes: item.finding.bytes,
                risk: item.finding.risk,
                categoryID: item.category.id
            )
        }
        return (items, safeInScopeCount, checkedSafe)
    }

    // MARK: 聚合

    /// 当前视角的左栏基准（分类 + 字节）。
    func railItems(in scan: CompletedScan) -> [(category: ScanResultCategory, bytes: UInt64)] {
        railItems(from: analysis(in: scan))
    }

    func railItems(
        from analysis: ScanFindingsAnalysis
    ) -> [(category: ScanResultCategory, bytes: UInt64)] {
        switch tab {
        case .selected: return byteItems(analysis.classified.filter(\.isSelected))
        case .all: return byteItems(analysis.classified)
        case .skipped: return analysis.skippedItems.map { (category: $0.category, bytes: $0.bytes) }
        }
    }

    func byteItems(
        _ classified: [ClassifiedFinding]
    ) -> [(category: ScanResultCategory, bytes: UInt64)] {
        classified.map { (category: $0.category, bytes: $0.finding.bytes) }
    }

    /// 三段标签计数。
    func counts(from analysis: ScanFindingsAnalysis) -> ScanTabCounts {
        let skipped = analysis.skippedItems
        guard let selectedCategory else {
            return ScanTabCounts(
                selected: analysis.classified.count { $0.isSelected },
                all: analysis.classified.count,
                skipped: skipped.count
            )
        }
        return ScanTabCounts(
            selected: analysis.classified.count { $0.isSelected && $0.category == selectedCategory },
            all: analysis.classified.count { $0.category == selectedCategory },
            skipped: skipped.count { $0.category == selectedCategory }
        )
    }

    /// 按核心五大扫描域聚合统计（仅当存在域外发现项时追加「其他项目」行）。
    func summarize(
        items: [(category: ScanResultCategory, bytes: UInt64)],
        panel: PlanPanel,
        supplementedDomains: Set<ScanDomain> = []
    ) -> [ScanDomainSummary] {
        var bytes: [ScanResultCategory: UInt64] = [:]
        var counts: [ScanResultCategory: Int] = [:]
        for item in items {
            bytes[item.category, default: 0] = bytes[item.category, default: 0].saturatingAdding(item.bytes)
            counts[item.category, default: 0] += 1
        }

        let totalBytes = items.reduce(UInt64(0)) { $0.saturatingAdding($1.bytes) }
        func summary(_ category: ScanResultCategory, isIncluded: Bool) -> ScanDomainSummary {
            let categoryBytes = bytes[category, default: 0]
            return ScanDomainSummary(
                category: category,
                bytes: categoryBytes,
                count: counts[category, default: 0],
                share: totalBytes > 0 ? Double(categoryBytes) / Double(totalBytes) : 0,
                isIncludedInScan: isIncluded
            )
        }

        var summaries = ScanDomain.resultOrder.map {
            summary(
                .domain($0),
                isIncluded: $0.participates(in: panel) || supplementedDomains.contains($0)
            )
        }
        if counts[.other, default: 0] > 0 {
            summaries.append(summary(.other, isIncluded: true))
        }
        return summaries
    }

    // MARK: 筛选

    /// 按域筛选：`nil` 表示不筛（「全部」视角）。
    func filterFindings(
        _ classified: [ClassifiedFinding], to category: ScanResultCategory?
    ) -> [ClassifiedFinding] {
        guard let category else { return classified }
        return classified.filter { $0.category == category }
    }

    func filterSkipped(
        _ items: [SkippedFindingItem], to category: ScanResultCategory?
    ) -> [SkippedFindingItem] {
        guard let category else { return items }
        return items.filter { $0.category == category }
    }

    // MARK: 列表行

    private func findingRows(from analysis: ScanFindingsAnalysis) -> [ScanFindingRowItem] {
        guard tab != .skipped else { return [] }

        let base = tab == .all ? analysis.classified : analysis.classified.filter(\.isSelected)
        let ordered = sortedFindings(filterFindings(base, to: selectedCategory))
        let maxBytes = ordered.map(\.finding.bytes).max() ?? 0
        let showsFilteredBadge = (tab == .all)

        return ordered.map { item in
            ScanFindingRowItem(
                finding: item.finding,
                category: item.category,
                isSelected: item.isSelected,
                skipReason: showsFilteredBadge && !item.isSelected
                    ? analysis.reasonByFindingID[item.finding.id] : nil,
                relativeShare: maxBytes > 0 ? Double(item.finding.bytes) / Double(maxBytes) : 0,
                isChecked: checkedFindingIDs.contains(item.finding.id),
                isCleaned: cleanedFindingIDs.contains(item.finding.id)
            )
        }
    }

    private func skippedRows(from analysis: ScanFindingsAnalysis) -> [ScanSkippedRowItem] {
        guard tab == .skipped else { return [] }

        let items = sortedSkippedItems(filterSkipped(analysis.skippedItems, to: selectedCategory))
        let maxBytes = maxSkippedBytes(in: items)
        return items.map {
            ScanSkippedRowItem(
                item: $0,
                relativeShare: maxBytes > 0 ? Double($0.bytes) / Double(maxBytes) : 0
            )
        }
    }

    // MARK: 跳过项关联

    /// 跳过项关联：域归类直接取自已归类集合，命中即带回，不再单独 `ScanDomain.classify`。
    private func resolveSkipped(
        notes: [SkipNote], classified: [ClassifiedFinding], home: String
    ) -> (items: [SkippedFindingItem], reasonByFindingID: [String: String]) {
        let poolByPath = Dictionary(grouping: classified.filter { !$0.isSelected }) {
            $0.finding.path
        }
        let fallbackByPath = Dictionary(
            classified.map { ($0.finding.path, $0) }, uniquingKeysWith: { first, _ in first })
        var cursorByPath: [String: Int] = [:]
        var reasonByFindingID: [String: String] = [:]
        var items: [SkippedFindingItem] = []
        items.reserveCapacity(notes.count)

        for (index, note) in notes.enumerated() {
            guard let path = note.path else {
                items.append(
                    SkippedFindingItem(
                        id: "skip-\(index)", path: nil, reason: note.reason,
                        finding: nil, category: .other
                    )
                )
                continue
            }

            let matched = matchedFinding(
                path: path, pool: poolByPath, fallback: fallbackByPath,
                cursor: &cursorByPath)
            if let matched {
                reasonByFindingID[matched.finding.id] = note.reason
            }
            items.append(
                SkippedFindingItem(
                    id: "skip-\(index)-\(path)", path: path, reason: note.reason,
                    finding: matched?.finding,
                    category: matched?.category ?? ScanDomain.classifyPath(path, home: home)
                )
            )
        }

        return (items, reasonByFindingID)
    }

    /// 同一路径可能对应多条发现：按出现顺序依次配给，用尽后回落到该路径的首条。
    private func matchedFinding(
        path: String,
        pool: [String: [ClassifiedFinding]]?,
        fallback: [String: ClassifiedFinding],
        cursor: inout [String: Int]
    ) -> ClassifiedFinding? {
        guard let candidates = pool?[path] else { return fallback[path] }
        let index = cursor[path, default: 0]
        guard index < candidates.count else { return fallback[path] }
        cursor[path] = index + 1
        return candidates[index]
    }

    // MARK: 排序

    func sortedFindings(_ classified: [ClassifiedFinding]) -> [ClassifiedFinding] {
        classified.sorted { lhs, rhs in
            compareMetrics(
                lhsBytes: lhs.finding.bytes, lhsAgeDays: lhs.finding.ageDays, lhsTie: lhs.finding.path,
                rhsBytes: rhs.finding.bytes, rhsAgeDays: rhs.finding.ageDays, rhsTie: rhs.finding.path
            )
        }
    }

    func sortedSkippedItems(_ items: [SkippedFindingItem]) -> [SkippedFindingItem] {
        items.sorted { lhs, rhs in
            if (lhs.finding != nil) != (rhs.finding != nil) {
                return lhs.finding != nil
            }
            return compareMetrics(
                lhsBytes: lhs.bytes, lhsAgeDays: lhs.ageDays, lhsTie: lhs.path ?? lhs.id,
                rhsBytes: rhs.bytes, rhsAgeDays: rhs.ageDays, rhsTie: rhs.path ?? rhs.id
            )
        }
    }

    private func compareMetrics(
        lhsBytes: UInt64,
        lhsAgeDays: UInt64?,
        lhsTie: String,
        rhsBytes: UInt64,
        rhsAgeDays: UInt64?,
        rhsTie: String
    ) -> Bool {
        switch sort {
        case .bytesDescending:
            if lhsBytes != rhsBytes { return lhsBytes > rhsBytes }
            return lhsTie < rhsTie
        case .ageDaysDescending:
            switch (lhsAgeDays, rhsAgeDays) {
            case let (leftAge?, rightAge?):
                if leftAge != rightAge { return leftAge > rightAge }
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            case (nil, nil):
                break
            }
            if lhsBytes != rhsBytes { return lhsBytes > rhsBytes }
            return lhsTie < rhsTie
        }
    }
}

// MARK: - 共享筛选

extension UInt64 {
    func saturatingAdding(_ other: UInt64) -> UInt64 {
        let (sum, overflow) = addingReportingOverflow(other)
        return overflow ? UInt64.max : sum
    }
}
