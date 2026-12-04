import Testing

@testable import RinseContract
@testable import RinseUI

/// 扫描结果域归类、左侧统计汇总、跨视角过滤与排序逻辑测试。
@Suite struct ScanResultQueryTests {
    private static func makeScan(panel: PlanPanel = .standard) -> CompletedScan {
        let findings: [Finding] = [
            Finding(
                id: "user-caches-1",
                path: "/Users/alice/Library/Caches/Google",
                kind: .cache,
                bytes: 500_000,
                risk: .safe,
                ageDays: 10,
                note: "12 个文件"
            ),
            Finding(
                id: "user-caches-brew",
                path: "/Users/alice/Library/Caches/Homebrew",
                kind: .cache,
                bytes: 200_000,
                risk: .safe,
                ageDays: 10,
                note: "12 个文件"
            ),
            Finding(
                id: "pkg-manager-caches-1",
                path: "/Users/alice/.npm/_cacache",
                kind: .cache,
                bytes: 400_000,
                risk: .safe,
                ageDays: 5,
                note: "12 个文件"
            ),
            Finding(
                id: "user-logs-1",
                path: "/Users/alice/Library/Logs/DiagnosticReports",
                kind: .log,
                bytes: 300_000,
                risk: .safe,
                ageDays: nil,
                note: "12 个文件"
            ),
            Finding(
                id: "xcode-derived-1",
                path: "/Users/alice/Library/Developer/Xcode/DerivedData/App",
                kind: .derivedData,
                bytes: 800_000,
                risk: .safe,
                ageDays: nil,
                note: "12 个文件"
            ),
            Finding(
                id: "large-1",
                path: "/Users/alice/Downloads/Big.dmg",
                kind: .largeFile,
                bytes: 900_000,
                risk: .caution,
                ageDays: 45,
                note: "12 个文件"
            ),
        ]
        let skipped: [SkipNote] = [
            SkipNote(
                path: "/Users/alice/Library/Developer/Xcode/DerivedData/App",
                reason: "类型 derived_data 不在本档位范围"
            ),
            SkipNote(
                path: "/Users/alice/Downloads/Big.dmg",
                reason: "风险 caution 超出本档位上限 safe"
            ),
        ]
        let plan = Plan.fixture(
            panel: panel,
            findings: findings,
            selectedIDs: ["user-caches-1", "user-caches-brew", "pkg-manager-caches-1", "user-logs-1"],
            skipped: skipped,
            reclaimableBytes: 1_400_000
        )
        return CompletedScan(home: "/Users/alice", plan: plan)
    }

    @Test func classifySplitsPackageManagersAndCollapsedCacheTargetsIntoMatchingDomains() {
        let home = "/Users/alice"

        let appCache = Finding(
            id: "user-caches-abc",
            path: "/Users/alice/Library/Caches/go-build",
            kind: .cache,
            bytes: 1_000,
            risk: .safe,
            ageDays: 1,
            note: "12 个文件"
        )
        let nestedBrew = Finding(
            id: "user-caches-brew",
            path: "/Users/alice/Library/Caches/Homebrew",
            kind: .cache,
            bytes: 1_000,
            risk: .safe,
            ageDays: 1,
            note: "12 个文件"
        )
        let nestedPnpm = Finding(
            id: "user-caches-pnpm",
            path: "/Users/alice/Library/Caches/pnpm",
            kind: .cache,
            bytes: 1_000,
            risk: .safe,
            ageDays: 1,
            note: "12 个文件"
        )
        let explicitPkg = Finding(
            id: "pkg-manager-caches-npm",
            path: "/Users/alice/.npm/_cacache",
            kind: .cache,
            bytes: 1_000,
            risk: .safe,
            ageDays: 1,
            note: "12 个文件"
        )
        let simCache = Finding(
            id: "simulator-caches-sim",
            path: "/Users/alice/Library/Developer/CoreSimulator/Caches",
            kind: .cache,
            bytes: 1_000,
            risk: .caution,
            ageDays: 30,
            note: "12 个文件"
        )
        let saved = Finding(
            id: "saved-state-app",
            path: "/Users/alice/Library/Saved Application State/App.savedState",
            kind: .savedState,
            bytes: 1_000,
            risk: .caution,
            ageDays: 10,
            note: "12 个文件"
        )

        #expect(ScanDomain.classify(appCache, home: home) == .domain(.appCaches))
        #expect(ScanDomain.classify(nestedBrew, home: home) == .domain(.pkgCaches))
        #expect(ScanDomain.classify(nestedPnpm, home: home) == .domain(.pkgCaches))
        #expect(ScanDomain.classify(explicitPkg, home: home) == .domain(.pkgCaches))
        #expect(ScanDomain.classify(simCache, home: home) == .domain(.devArtifacts))
        #expect(ScanDomain.classify(saved, home: home) == .domain(.savedState))
    }

    @Test func domainSummariesAggregateActiveDomainBytesCountsAndConditionalOtherBucket() {
        let scan = Self.makeScan()
        var query = ScanResultQuery(tab: .selected)

        let selectedSummaries = query.domainSummaries(in: scan)
        #expect(selectedSummaries.map(\.category) == ScanDomain.resultOrder.map(ScanResultCategory.domain))
        #expect(
            selectedSummaries.first(where: { $0.category == .domain(.appCaches) })
                == ScanDomainSummary(
                    category: .domain(.appCaches),
                    bytes: 500_000,
                    count: 1,
                    share: 500_000.0 / 1_400_000.0,
                    isIncludedInScan: true
                )
        )
        #expect(
            selectedSummaries.first(where: { $0.category == .domain(.pkgCaches) })
                == ScanDomainSummary(
                    category: .domain(.pkgCaches),
                    bytes: 600_000,
                    count: 2,
                    share: 600_000.0 / 1_400_000.0,
                    isIncludedInScan: true
                )
        )
        #expect(query.compositionSegments(in: scan).count == 3)

        // 切到 `.all` 时纳入开发构建产物与 `.largeFile`，应出现 `.other` 兜底分类行；构成条始终锚定建议清理。
        query.selectTab(.all, in: scan)
        let allSummaries = query.domainSummaries(in: scan)
        #expect(allSummaries.contains { $0.category == .other && $0.count == 1 && $0.bytes == 900_000 })
        #expect(allSummaries.first(where: { $0.category == .domain(.devArtifacts) })?.bytes == 800_000)
        #expect(query.compositionSegments(in: scan).count == 3)

        // 切到 `.skipped` 时统计已过滤项分域归属。
        query.selectTab(.skipped, in: scan)
        let skippedSummaries = query.domainSummaries(in: scan)
        #expect(skippedSummaries.first(where: { $0.category == .domain(.devArtifacts) })?.count == 1)
        #expect(skippedSummaries.contains { $0.category == .other && $0.count == 1 && $0.bytes == 900_000 })
    }

    @Test func quickPanelMarksExcludedDomainsHonestInSummaries() {
        let scan = Self.makeScan(panel: .quick)
        let query = ScanResultQuery(tab: .selected)
        let summaries = query.domainSummaries(in: scan)

        #expect(summaries.first(where: { $0.category == .domain(.appCaches) })?.isIncludedInScan == true)
        #expect(summaries.first(where: { $0.category == .domain(.pkgCaches) })?.isIncludedInScan == true)
        #expect(summaries.first(where: { $0.category == .domain(.logs) })?.isIncludedInScan == true)
        #expect(summaries.first(where: { $0.category == .domain(.devArtifacts) })?.isIncludedInScan == false)
        #expect(summaries.first(where: { $0.category == .domain(.savedState) })?.isIncludedInScan == false)
    }

    @Test func filteredFindingsFiltersBySelectedCategory() {
        let scan = Self.makeScan()
        var query = ScanResultQuery(tab: .all, selectedCategory: .domain(.pkgCaches), sort: .bytesDescending)

        #expect(query.filteredFindings(in: scan).map(\.id) == ["pkg-manager-caches-1", "user-caches-brew"])

        query.selectedCategory = .domain(.devArtifacts)
        #expect(query.filteredFindings(in: scan).map(\.id) == ["xcode-derived-1"])
    }

    @Test func tabCountsAndSkippedItemsSyncBidirectionallyWithSelectedCategory() {
        let scan = Self.makeScan()
        var query = ScanResultQuery(tab: .selected)
        #expect(query.tabCounts(in: scan) == ScanTabCounts(selected: 4, all: 6, skipped: 2))

        // 左侧选「包管理器缓存」：三个标签计数同步切到该域。
        query.selectCategory(.domain(.pkgCaches), in: scan)
        #expect(query.tabCounts(in: scan) == ScanTabCounts(selected: 2, all: 2, skipped: 0))

        // 左侧选「开发构建产物」后切到「已过滤」，保留左栏选中并过滤跳过明细。
        query.selectCategory(.domain(.devArtifacts), in: scan)
        #expect(query.tabCounts(in: scan) == ScanTabCounts(selected: 0, all: 1, skipped: 1))
        query.selectTab(.skipped, in: scan)
        #expect(query.tab == .skipped)
        #expect(query.selectedCategory == .domain(.devArtifacts))
        #expect(query.filteredSkippedItems(in: scan).map(\.finding?.id) == ["xcode-derived-1"])

        // 切回「全部」时保留当前「已过滤」视角，展示全量已过滤项并按体积降序。
        query.selectCategory(nil, in: scan)
        #expect(query.tab == .skipped)
        #expect(query.filteredSkippedItems(in: scan).map(\.finding?.id) == ["large-1", "xcode-derived-1"])
    }

    @Test func skippedItemsFallBackToPathClassificationWhenFindingAbsent() {
        let orphanPlan = Plan.fixture(
            panel: .quick,
            findings: [],
            selectedIDs: [],
            skipped: [
                SkipNote(path: "/Users/alice/Library/Caches/Homebrew/tmp", reason: "小于阈值 1 MiB"),
                SkipNote(reason: "无路径兜底原因"),
            ]
        )
        let scan = CompletedScan(home: "/Users/alice", plan: orphanPlan)
        var query = ScanResultQuery(tab: .skipped, selectedCategory: .domain(.pkgCaches))

        #expect(query.tabCounts(in: scan) == ScanTabCounts(selected: 0, all: 0, skipped: 1))
        #expect(query.filteredSkippedItems(in: scan).map(\.reason) == ["小于阈值 1 MiB"])

        query.selectCategory(.other, in: scan)
        #expect(query.tabCounts(in: scan) == ScanTabCounts(selected: 0, all: 0, skipped: 1))
        #expect(query.filteredSkippedItems(in: scan).map(\.reason) == ["无路径兜底原因"])
    }

    @Test func reconcilePreservesCoreDomainsAndDropsMissingOtherCategory() {
        let firstScan = Self.makeScan()
        var query = ScanResultQuery(tab: .all, selectedCategory: .other)
        #expect(firstScan.plan.findings.count == 6)

        let secondPlan = Plan.fixture(
            findings: [.fixture(id: "user-caches-only", path: "/Users/alice/Library/Caches/demo")],
            selectedIDs: ["user-caches-only"],
            reclaimableBytes: 5_000_000
        )
        let secondScan = CompletedScan(home: "/Users/alice", plan: secondPlan)
        query.reconcile(with: secondScan)
        #expect(query.selectedCategory == nil)

        var persistentDomainQuery = ScanResultQuery(tab: .selected, selectedCategory: .domain(.devArtifacts))
        persistentDomainQuery.reconcile(with: secondScan)
        #expect(persistentDomainQuery.selectedCategory == .domain(.devArtifacts))
    }

    @Test func sortByBytesDescendingAndAgeDaysDescendingOrderDeterministically() {
        let scan = Self.makeScan()
        let bytesQuery = ScanResultQuery(tab: .all, sort: .bytesDescending)
        #expect(
            bytesQuery.filteredFindings(in: scan).map(\.id) == [
                "large-1",
                "xcode-derived-1",
                "user-caches-1",
                "pkg-manager-caches-1",
                "user-logs-1",
                "user-caches-brew",
            ]
        )

        let ageQuery = ScanResultQuery(tab: .all, sort: .ageDaysDescending)
        #expect(
            ageQuery.filteredFindings(in: scan).map(\.id) == [
                "large-1",
                "user-caches-1",
                "user-caches-brew",
                "pkg-manager-caches-1",
                "xcode-derived-1",
                "user-logs-1",
            ]
        )
    }

    // MARK: - 一次性快照（ScanResultsSnapshot）

    /// 快照必须与逐项查询方法给出完全一致的结果：快照只是把同一套算法算一遍并留住。
    @Test func snapshotMatchesThePerCallQueriesAcrossEveryTab() {
        let scan = Self.makeScan()

        for tab in ScanResultTab.allCases {
            for category in [nil, ScanResultCategory.domain(.pkgCaches), .other] as [ScanResultCategory?] {
                for sort in ScanResultSort.allCases {
                    let query = ScanResultQuery(tab: tab, selectedCategory: category, sort: sort)
                    let snapshot = query.snapshot(for: scan)

                    #expect(snapshot.compositionSegments == query.compositionSegments(in: scan))
                    #expect(snapshot.domainSummaries == query.domainSummaries(in: scan))
                    #expect(snapshot.railTotalBytes == query.railTotalBytes(in: scan))
                    #expect(snapshot.railTotalCount == query.railTotalCount(in: scan))
                    #expect(snapshot.tabCounts == query.tabCounts(in: scan))
                    // 两个列表各自只在对应视角填充：非当前视角的行集为空，正是视图渲染的口径。
                    if query.tab == .skipped {
                        #expect(snapshot.findingRows.isEmpty)
                        #expect(snapshot.skippedRows.map(\.item.id) == query.filteredSkippedItems(in: scan).map(\.id))
                    } else {
                        #expect(snapshot.skippedRows.isEmpty)
                        #expect(snapshot.findingRows.map(\.finding.id) == query.filteredFindings(in: scan).map(\.id))
                    }
                    #expect(
                        snapshot.allCategoryCountForEmptyState
                            == (category.map { query.allFindingCount(for: $0, in: scan) } ?? 0)
                    )
                }
            }
        }
    }

    /// 「已过滤」视角下不该产出发现行，反之亦然；排序切换只换顺序不换集合。
    @Test func snapshotKeepsTabsAndSortsDisjointAndStable() {
        let scan = Self.makeScan()

        let selected = ScanResultQuery(tab: .selected).snapshot(for: scan)
        #expect(selected.skippedRows.isEmpty)
        #expect(selected.findingRows.count == 4)
        #expect(selected.hasSortableSkipped == false)

        let skipped = ScanResultQuery(tab: .skipped).snapshot(for: scan)
        #expect(skipped.findingRows.isEmpty)
        #expect(skipped.skippedRows.count == 2)
        #expect(skipped.hasSortableSkipped)

        let byBytes = ScanResultQuery(tab: .all, sort: .bytesDescending).snapshot(for: scan)
        let byAge = ScanResultQuery(tab: .all, sort: .ageDaysDescending).snapshot(for: scan)
        #expect(Set(byBytes.findingRows.map(\.id)) == Set(byAge.findingRows.map(\.id)))
        #expect(byBytes.findingRows.map(\.id) != byAge.findingRows.map(\.id))
        #expect(byBytes.findingRows.first?.id == "large-1")
    }

    /// 行内相对体积按当前列表最大值归一，最大行恰为 1，其余落在 0…1。
    @Test func snapshotNormalizesRowSharesAgainstListMaximum() throws {
        let scan = Self.makeScan()
        let snapshot = ScanResultQuery(tab: .all).snapshot(for: scan)

        let top = try #require(snapshot.findingRows.first)
        #expect(top.finding.id == "large-1")
        #expect(top.relativeShare == 1)
        #expect(snapshot.maxBytes == 900_000)
        #expect(snapshot.findingRows.allSatisfy { $0.relativeShare > 0 && $0.relativeShare <= 1 })

        // 已过滤列表单独归一，不与发现列表共用极值。
        let skipped = ScanResultQuery(tab: .skipped).snapshot(for: scan)
        #expect(skipped.maxBytes == 900_000)
        #expect(skipped.skippedRows.first?.item.finding?.id == "large-1")
        #expect(skipped.skippedRows.first?.relativeShare == 1)
    }

    /// 只有「全部发现」视角的未入选项才带跳过原因；建议清理视角带原因就说明越界了。
    @Test func snapshotAttachesSkipReasonOnlyToAllTabUnselectedRows() {
        let scan = Self.makeScan()

        let all = ScanResultQuery(tab: .all).snapshot(for: scan)
        let reasons = all.findingRows.compactMap(\.skipReason)
        #expect(reasons.count == 2)
        #expect(all.findingRows.filter { $0.isSelected }.allSatisfy { $0.skipReason == nil })

        let selected = ScanResultQuery(tab: .selected).snapshot(for: scan)
        #expect(selected.findingRows.allSatisfy { $0.skipReason == nil })
        #expect(selected.findingRows.allSatisfy { $0.isSelected })
    }

    // MARK: - 域归类边界

    /// 未知 `EntryKind` 与未知路径都稳定落到 `.other`，不抛错也不吞进某个具体域。
    @Test func unknownKindAndUnknownPathFallBackToOther() {
        let home = "/Users/alice"

        let unknownKind = Finding(
            id: "mystery-kind-1",
            path: "/Users/alice/Library/Caches/mystery",
            kind: .unknown,
            bytes: 1_000,
            risk: .safe,
            ageDays: 1,
            note: "12 个文件"
        )
        let unknownPath = Finding(
            id: "mystery-path-1",
            path: "/Users/alice/Desktop/random.bin",
            kind: .other,
            bytes: 1_000,
            risk: .safe,
            ageDays: 1,
            note: "12 个文件"
        )

        #expect(ScanDomain.classify(unknownKind, home: home) == .other)
        #expect(ScanDomain.classify(unknownPath, home: home) == .other)
        #expect(ScanDomain.classifyPath("/Users/alice/Desktop/random.bin", home: home) == .other)
    }

    /// 选中 `.other` 后若换到没有域外条目的视角，`reconcile` 应把选择收回「全部」。
    @Test func otherSelectionResetsWhenNoOutOfDomainRowsRemain() {
        let scan = Self.makeScan()
        var query = ScanResultQuery(tab: .selected, selectedCategory: .other)
        #expect(query.tabCounts(in: scan).selected == 0)

        // 建议清理口径里没有 `.largeFile`，域外分类不存在 → 回到全部。
        query.reconcile(with: scan)
        #expect(query.selectedCategory == nil)

        // 全部发现口径里存在 `.largeFile` → 保留 `.other`。
        var allQuery = ScanResultQuery(tab: .all, selectedCategory: .other)
        allQuery.reconcile(with: scan)
        #expect(allQuery.selectedCategory == .other)
    }

    /// 嵌套在 `~/Library/Caches` 下的包管理器缓存必须归到 `.pkgCaches`，不能被吞进应用缓存。
    @Test func nestedPackageManagerPathsWinOverTheOuterCacheRule() {
        let home = "/Users/alice"
        let nested = [
            "/Users/alice/Library/Caches/pnpm",
            "/Users/alice/Library/Caches/pnpm/store/v11",
            "/Users/alice/Library/Caches/Homebrew",
            "/Users/alice/Library/Caches/Homebrew/downloads/abc",
            "/Users/alice/.npm/_cacache",
            "/Users/alice/.cargo/registry",
            "/Users/alice/Library/pnpm/store",
        ]

        for path in nested {
            #expect(ScanDomain.classifyPath(path, home: home) == .domain(.pkgCaches), "\(path) 应归入包管理器缓存")
        }

        // 兄弟目录仍归应用缓存，说明规则没有过度吞并。
        #expect(ScanDomain.classifyPath("/Users/alice/Library/Caches/go-build", home: home) == .domain(.appCaches))
        #expect(ScanDomain.classifyPath("/Users/alice/Library/Caches", home: home) == .domain(.appCaches))
    }
}
