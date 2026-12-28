import RinseContract

/// 一次完成的扫描：计划，以及它是对着哪个扫描根做的。
package struct CompletedScan: Equatable, Sendable {
    /// 这次扫描的根；候选项的路径都在它之内。
    package let home: String
    package let plan: Plan
    /// 入选项的 id 集合，供结果表逐行标记。
    let selectedFindingIDs: Set<String>
    /// 后台预计算的首帧视图缓存：有值即代表快照与历史增量均已就绪，无需额外布尔标记。
    struct Precomputed: Sendable {
        let query: ScanResultQuery
        let snapshot: ScanResultsSnapshot
        let delta: ScanDeltaSnapshot?
    }

    /// 通过左栏「就地按需补扫」额外补齐过的扫描域集合。
    package let supplementedDomains: Set<ScanDomain>
    let precomputed: Precomputed?

    init(
        home: String,
        plan: Plan,
        supplementedDomains: Set<ScanDomain> = [],
        precomputed: Precomputed? = nil
    ) {
        self.home = home
        self.plan = plan
        selectedFindingIDs = Set(plan.selected.map(\.findingID))
        self.supplementedDomains = supplementedDomains
        self.precomputed = precomputed
    }

    package static func == (lhs: CompletedScan, rhs: CompletedScan) -> Bool {
        lhs.home == rhs.home
            && lhs.plan == rhs.plan
            && lhs.supplementedDomains == rhs.supplementedDomains
    }

    /// 在后台线程一次性完成首帧快照与历史增量对账，确保切入结果页首帧零主线程重计算与磁盘 I/O。
    static func prepare(home: String, plan: Plan) -> CompletedScan {
        let base = CompletedScan(home: home, plan: plan)
        var query = ScanResultQuery(
            checkedFindingIDs: ScanResultQuery.checkedIDsByDefault(for: base),
            cleanedFindingIDs: []
        )
        query.reconcile(with: base)
        let snapshot = query.snapshot(for: base)
        let delta = ScanDeltaStore.reconcile(scan: base)
        return CompletedScan(
            home: home,
            plan: plan,
            precomputed: Precomputed(query: query, snapshot: snapshot, delta: delta)
        )
    }

    /// 该分类是否在本次扫描（含就地按需补扫）中被遍历过。
    package func includes(_ category: ScanResultCategory) -> Bool {
        switch category {
        case .domain(let domain):
            return domain.participates(in: plan.panel) || supplementedDomains.contains(domain)
        case .other:
            return true
        }
    }

    /// 将单个扫描域的按需补扫结果无损合并到当前扫描计划中。
    ///
    /// 仅提取并替换归属于 `domain` 的发现项、建议清理项与过滤说明，保留其余域的既有结果与时间戳。
    package func merging(domain: ScanDomain, supplementPlan: Plan) -> CompletedScan {
        let targetCategory = ScanResultCategory.domain(domain)
        let newFindings = supplementPlan.findings.filter {
            ScanDomain.classify($0, home: home) == targetCategory
        }
        let newFindingIDs = Set(newFindings.map(\.id))
        let newSelected = supplementPlan.selected.filter { newFindingIDs.contains($0.findingID) }
        let newSkipped = supplementPlan.skipped.filter { note in
            guard let path = note.path else { return false }
            return ScanDomain.classifyPath(path, home: home) == targetCategory
        }

        let keptFindings = plan.findings.filter {
            ScanDomain.classify($0, home: home) != targetCategory
        }
        let keptFindingIDs = Set(keptFindings.map(\.id))
        let keptSelected = plan.selected.filter { keptFindingIDs.contains($0.findingID) }
        let keptSkipped = plan.skipped.filter { note in
            guard let path = note.path else { return true }
            return ScanDomain.classifyPath(path, home: home) != targetCategory
        }

        let mergedFindings = keptFindings + newFindings
        let mergedSelected = keptSelected + newSelected
        let mergedSkipped = keptSkipped + newSkipped
        let mergedSelectedIDs = Set(mergedSelected.map(\.findingID))
        let mergedReclaimable =
            mergedFindings
            .filter { mergedSelectedIDs.contains($0.id) }
            .reduce(UInt64(0)) { $0.saturatingAdding($1.bytes) }

        let mergedStats = ScanStats(
            files: plan.scan.files.saturatingAdding(supplementPlan.scan.files),
            elapsedMs: plan.scan.elapsedMs.saturatingAdding(supplementPlan.scan.elapsedMs),
            walker: plan.scan.walker,
            isPartial: plan.scan.isPartial || supplementPlan.scan.isPartial,
            unreadableDirs: plan.scan.unreadableDirs.saturatingAdding(supplementPlan.scan.unreadableDirs)
        )
        let mergedPlan = Plan(
            panel: plan.panel,
            generatedAtUnix: plan.generatedAtUnix,
            findings: mergedFindings,
            selected: mergedSelected,
            skipped: mergedSkipped,
            reclaimableBytes: mergedReclaimable,
            dispatch: plan.dispatch,
            scan: mergedStats
        )
        return CompletedScan(
            home: home,
            plan: mergedPlan,
            supplementedDomains: supplementedDomains.union([domain])
        )
    }
}
