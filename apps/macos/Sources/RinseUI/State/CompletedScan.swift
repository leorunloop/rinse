import RinseContract

/// 一次完成的扫描：计划，以及它是对着哪个扫描根做的。
package struct CompletedScan: Equatable, Sendable {
    /// 这次扫描的根；候选项的路径都在它之内。
    package let home: String
    package let plan: Plan
    /// 入选项的 id 集合，供结果表逐行标记。
    let selectedFindingIDs: Set<String>
    /// 通过左栏「就地按需补扫」额外补齐过的扫描域集合。
    package let supplementedDomains: Set<ScanDomain>

    init(home: String, plan: Plan, supplementedDomains: Set<ScanDomain> = []) {
        self.home = home
        self.plan = plan
        selectedFindingIDs = Set(plan.selected.map(\.findingID))
        self.supplementedDomains = supplementedDomains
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
