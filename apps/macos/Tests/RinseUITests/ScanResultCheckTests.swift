import Testing

@testable import RinseContract
@testable import RinseUI

/// 一键清理的勾选状态：默认只勾 Safe、行内切换、表头全选与待清理集合。
///
/// 与 `ScanResultQueryTests` 分开：那边测筛选与统计，这边测「哪些会被清掉」。
@Suite struct ScanResultCheckTests {
    private static func makeScan() -> CompletedScan {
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
                risk: .caution,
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
        let plan = Plan.fixture(
            panel: .standard,
            findings: findings,
            selectedIDs: ["user-caches-1", "user-caches-brew", "pkg-manager-caches-1", "user-logs-1"],
            skipped: [
                SkipNote(path: "/Users/alice/Library/Developer/Xcode/DerivedData/App", reason: "风险超出上限"),
                SkipNote(path: "/Users/alice/Downloads/Big.dmg", reason: "风险超出上限"),
            ],
            reclaimableBytes: 1_400_000
        )
        return CompletedScan(home: "/Users/alice", plan: plan)
    }

    // MARK: - 勾选状态

    /// 默认只勾「删了不影响你正在做的事」的那一档。
    ///
    /// 这正是产品判断落地的位置：`pkg-manager-caches` 被判为 Safe，但它删了要重新下载、
    /// 离线装不上依赖，所以**不进默认勾选**。默认集合 = 应用缓存 + 日志。
    @Test func defaultChecksCoverOnlyTheSafestTier() {
        let scan = Self.makeScan()
        let checked = ScanResultQuery.checkedIDsByDefault(for: scan)

        // 入选项里属于 appCaches / logs 的才默认勾上。
        // 注意 `user-caches-brew`（Homebrew 缓存）虽然 id 前缀是 user-caches，
        // 但按路径被归到包管理器缓存，因此也不在默认集合里。
        #expect(
            checked.sorted() == ["user-caches-1", "user-logs-1"],
            "实际默认勾选：\(checked.sorted())"
        )

        // 包管理器缓存是 Safe 但不默认勾：删了要重新下载。
        #expect(!checked.contains("pkg-manager-caches-1"))
        #expect(!checked.contains("user-caches-brew"))
        // 未入选的 Caution 项更不可能在默认集合里。
        #expect(!checked.contains("xcode-derived-1"))
        #expect(!checked.contains("large-1"))
    }

    /// 行内切换：勾上再取消，回到原状；已清理项不允许再勾。
    @Test func toggleCheckFlipsAndIgnoresCleanedRows() {
        let scan = Self.makeScan()
        var query = ScanResultQuery(checkedFindingIDs: ScanResultQuery.checkedIDsByDefault(for: scan))

        query.toggleCheck("xcode-derived-1")
        #expect(query.checkedFindingIDs.contains("xcode-derived-1"))

        query.toggleCheck("xcode-derived-1")
        #expect(!query.checkedFindingIDs.contains("xcode-derived-1"))

        // 已移入废纸篓的条目状态被冻结：点了既不勾上，也不取消。
        query.cleanedFindingIDs.insert("large-1")
        query.toggleCheck("large-1")
        #expect(!query.checkedFindingIDs.contains("large-1"))

        // 原本已勾选的条目变成「已清理」后，同样不能再被取消。
        query.cleanedFindingIDs.insert("user-caches-1")
        query.toggleCheck("user-caches-1")
        #expect(query.checkedFindingIDs.contains("user-caches-1"))
    }

    /// 表头全选只作用于 Safe：取消全选后仍保留用户手动勾的谨慎项。
    @Test func selectAllSafeTogglesOnlySafeFindings() {
        let scan = Self.makeScan()
        var query = ScanResultQuery()

        query.setAllSafeChecked(true, in: scan)
        // 「全选」覆盖全部 Safe 入选项，比默认集合更大（含包缓存）。
        #expect(
            query.checkedFindingIDs
                == ["user-caches-1", "user-caches-brew", "pkg-manager-caches-1", "user-logs-1"]
        )

        // 手动勾一个谨慎项，再取消全选：它应当留下来。
        query.toggleCheck("xcode-derived-1")
        query.setAllSafeChecked(false, in: scan)
        #expect(query.checkedFindingIDs == ["xcode-derived-1"])
    }

    /// 待清理集合跟随左栏分类收窄，且排除已清理项。
    @Test func pendingItemsFollowCategoryAndExcludeCleaned() {
        let scan = Self.makeScan()
        var query = ScanResultQuery(checkedFindingIDs: ScanResultQuery.checkedIDsByDefault(for: scan))

        let all = query.snapshot(for: scan)
        #expect(all.pendingCount == 2)
        #expect(all.pendingItems.allSatisfy { $0.risk == .safe })

        // 包缓存这一栏默认一条都没勾，所以待清理为 0。
        query.selectedCategory = .domain(.pkgCaches)
        let scopedEmpty = query.snapshot(for: scan)
        #expect(scopedEmpty.pendingCount == 0)

        // 用户手动勾上之后才有。
        query.toggleCheck("pkg-manager-caches-1")
        let scoped = query.snapshot(for: scan)
        #expect(scoped.pendingCount == 1)
        #expect(scoped.pendingItems.first?.findingID == "pkg-manager-caches-1")

        // 标记已清理后，待清理集合同步缩小。
        query.cleanedFindingIDs = ["pkg-manager-caches-1"]
        let afterClean = query.snapshot(for: scan)
        #expect(afterClean.pendingCount == 0)
    }

    /// 全选后表头应显示「取消全选」：分子分母必须同口径。
    ///
    /// 曾经的 bug：分母把「已清理」的 Safe 项也算进去，清理后分母永远大于分子，
    /// 按钮就卡在「全选安全项」再也不会变成「取消全选」。
    @Test func selectAllStateAgreesAfterPartialClean() {
        let scan = Self.makeScan()
        var query = ScanResultQuery(checkedFindingIDs: ScanResultQuery.checkedIDsByDefault(for: scan))

        // 先手动补全，让状态变成「全选」。
        query.setAllSafeChecked(true, in: scan)
        let fresh = query.snapshot(for: scan)
        #expect(fresh.allSafeAreChecked)
        #expect(fresh.canSelectAllSafe)

        // 清掉一条之后：剩下的 Safe 项仍然全勾着，状态必须还是「已全选」。
        query.cleanedFindingIDs = ["user-caches-1"]
        query.checkedFindingIDs.subtract(["user-caches-1"])
        let afterClean = query.snapshot(for: scan)
        #expect(afterClean.allSafeAreChecked)

        // 再取消一条：这才算「没全选」。
        query.toggleCheck("user-caches-brew")
        let partial = query.snapshot(for: scan)
        #expect(!partial.allSafeAreChecked)
        #expect(partial.canSelectAllSafe)
    }

    /// 分母必须是「当前可见的行」，不是全部发现。
    ///
    /// 曾经的 bug：`pendingItems` 拿全量 classified 统计安全项，
    /// 而「建议清理」只显示 `plan.selected`。于是分母永远大于分子，
    /// 表头即使全部勾上也只会显示「全选安全项」，点它毫无反应。
    @Test func selectAllStateIsScopedToVisibleRows() {
        // 6 条发现里只有 4 条入选（另两条是 Caution 且未入选）。
        let scan = Self.makeScan()
        var query = ScanResultQuery(checkedFindingIDs: ScanResultQuery.checkedIDsByDefault(for: scan))

        // 默认集合不含包缓存，所以「全部 Safe 已勾」为假——这正是新策略的样子。
        let selectedTab = query.snapshot(for: scan)
        #expect(!selectedTab.allSafeAreChecked, "默认只勾最安全一档，包缓存仍空着")

        // 切到「全部发现」：多出两条未勾选的 Caution 项，但它们不是 Safe，不影响判定。
        query.tab = .all
        let allTab = query.snapshot(for: scan)
        #expect(!allTab.allSafeAreChecked)
    }
}
