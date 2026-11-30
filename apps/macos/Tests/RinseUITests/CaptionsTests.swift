import Testing

@testable import RinseContract
@testable import RinseUI

/// 由数据拼出来的几句说明。
@Suite struct CaptionsTests {
    private func plan(isPartial: Bool, unreadableDirs: UInt64) -> Plan {
        .fixture(
            findings: [.fixture(id: "a"), .fixture(id: "b"), .fixture(id: "c")],
            selectedIDs: ["a", "b"],
            scan: .fixture(isPartial: isPartial, unreadableDirs: unreadableDirs)
        )
    }

    @Test func aCompleteScanIsStatedPlainly() {
        #expect(plan(isPartial: false, unreadableDirs: 0).reclaimableCaption == "入选 2 项 · 共 3 个候选项")
    }

    @Test func unreadableDirectoriesMakeItALowerBound() {
        #expect(
            plan(isPartial: false, unreadableDirs: 11).reclaimableCaption == "至少约 · 入选 2 项 · 11 个目录不可读"
        )
    }

    @Test func anExhaustedTimeBudgetMakesItALowerBoundWithoutClaimingUnreadableDirectories() {
        // 时限内没扫完、但没有目录读不到：不能写成「0 个目录不可读」。
        #expect(
            plan(isPartial: true, unreadableDirs: 0).reclaimableCaption == "至少约 · 入选 2 项 · 扫描按时限提前收尾"
        )
    }

    @Test func bothCausesAreNamedWhenBothApply() {
        #expect(
            plan(isPartial: true, unreadableDirs: 4).reclaimableCaption
                == "至少约 · 入选 2 项 · 4 个目录不可读 · 扫描按时限提前收尾"
        )
    }

    @Test func scanCaptionNamesTheWalkerTheFileCountAndTheDuration() {
        let stats = ScanStats.fixture(files: 1_051_788, elapsedMs: 7_849, walker: .fast)

        #expect(stats.caption == "fast · 1,051,788 文件 · 7.8 秒")
    }

    @Test func diskCaptionSeparatesPurgeableSpaceFromTheAvailableFigure() {
        let disk = DiskStat(
            totalBytes: 1_000_000_000_000,
            availableBytes: 600_000_000_000,
            importantAvailableBytes: 606_400_000_000
        )

        #expect(disk.availabilityCaption == "可用率 60.6% · 其中可清除 6.4 GB")
    }

    @Test func cpuCaptionListsTheBreakdownOverTheCoveredSeconds() {
        let average = CPUAverage(
            usagePercent: 13.9,
            systemPercent: 5.1,
            userPercent: 8.8,
            idlePercent: 86.04,
            coveredSeconds: 3
        )

        #expect(average.caption == "近 3 秒 · 系统 5.1 · 用户 8.8 · 空闲 86.0")
    }
}
