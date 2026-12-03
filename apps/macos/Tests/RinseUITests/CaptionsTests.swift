import Foundation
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

    @Test func cpuCaptionIncludesCoreCountOnlyWhenNonZero() {
        let average = CPUAverage(
            usagePercent: 14.0,
            systemPercent: 5.1,
            userPercent: 8.8,
            idlePercent: 86.0,
            coveredSeconds: 3,
            cores: 10
        )

        #expect(average.caption == "近 3 秒 · 系统 5.1 · 用户 8.8 · 空闲 86.0 · 10 核")
        #expect(average.caption(cores: 0) == "近 3 秒 · 系统 5.1 · 用户 8.8 · 空闲 86.0")
    }

    @Test func diskSummaryCaptionListsTotalUsedAndAvailablePercent() {
        let disk = DiskStat(
            totalBytes: 994_600_000_000,
            availableBytes: 604_300_000_000,
            importantAvailableBytes: 610_800_000_000
        )

        #expect(disk.summaryCaption == "994.6 GB 总量 · 已用 383.8 GB · 61.4% 可用")
    }

    @Test func memoryBreakdownCaptionIncludesAllFourComponents() {
        let memory = MemoryStat(
            totalBytes: 34_359_738_368,
            appBytes: 19_400_000_000,
            wiredBytes: 3_600_000_000,
            compressedBytes: 3_100_000_000,
            fileCacheBytes: 6_500_000_000,
            swapTotalBytes: 3_200_000_000,
            swapUsedBytes: 1_600_000_000,
            pressure: .warning
        )

        #expect(memory.pressureCaption == "压力：偏高")
        #expect(memory.breakdownCaption == "App 19.4 GB · 联动 3.6 GB · 压缩 3.1 GB · 缓存 6.5 GB（可回收）")
    }

    @Test func planScanSummaryAndDetailCaptionsFormatBothLines() throws {
        let utc = try #require(TimeZone(secondsFromGMT: 0))
        let plan = Plan(
            panel: .quick,
            generatedAtUnix: 3_723,
            findings: [.fixture(id: "a"), .fixture(id: "b"), .fixture(id: "c")],
            selected: [SelectedItem(findingID: "a")],
            skipped: [SkipNote(reason: "r1"), SkipNote(reason: "r2")],
            reclaimableBytes: 5_000_000,
            dispatch: DispatchTrace(reasons: ["用户指定档位"]),
            scan: .fixture(files: 1_042_494, elapsedMs: 6_700, walker: .fast, isPartial: false, unreadableDirs: 11)
        )

        #expect(plan.scanSummaryCaption(timeZone: utc) == "01:02:03 · 快洗 · fast · 1,042,494 文件 · 6.7 秒")
        #expect(plan.scanDetailCaption == "3 个候选 · 入选 1 · 跳过 2 · 11 个目录不可读")
        #expect(
            plan.compactScanSummaryCaption(timeZone: utc)
                == "01:02:03 · 快洗 · 1,042,494 文件 · 6.7 秒 · 3 候选 / 入选 1 · 11 个目录不可读"
        )
        #expect(plan.reclaimableTailCaption == "入选 1 项 · 11 个目录不可读")
    }

    @Test func systemInfoCaptionsHandleEmptyAndPopulatedFields() {
        let complete = SystemInfo(
            model: "Mac17,2",
            chip: "Apple M5",
            osVersion: "27.2.1",
            uptimeSeconds: 136_800,
            loadOne: 6.72,
            loadFive: 8.94,
            loadFifteen: 8.31
        )
        #expect(complete.loadCaption == "负载 6.7 / 8.9 / 8.3")
        #expect(complete.hardwareSummaryCaption == "Apple M5 · Mac17,2 · macOS 27.2.1")
        #expect(complete.uptimeCaption == "已运行 1 天 14 时")

        let partial = SystemInfo(model: "", chip: nil, osVersion: "", uptimeSeconds: nil, loadOne: 1.0)
        #expect(partial.loadCaption == nil)
        #expect(partial.hardwareSummaryCaption == "—")
        #expect(partial.uptimeCaption == "已运行 —")
    }

    @Test func powerAndIOTotalsCaptionsCoverAllStates() {
        #expect(PowerStat(onAc: true).summaryCaption == "交流供电")
        #expect(PowerStat(onAc: false).summaryCaption == "电池")
        #expect(
            PowerStat(onAc: true, batteryPercent: 45, isCharging: true).summaryCaption == "电池 45% · 充电中"
        )
        #expect(
            PowerStat(onAc: true, batteryPercent: 80, isCharging: false).summaryCaption == "电池 80% · 交流供电"
        )
        #expect(
            PowerStat(onAc: false, batteryPercent: 62, isCharging: false).summaryCaption == "电池 62% · 使用电池"
        )

        let richPower = PowerStat(
            onAc: false,
            batteryPercent: 62,
            isCharging: false,
            cycleCount: 120,
            healthPercent: 98,
            timeRemainingMinutes: 215
        )
        #expect(richPower.detailTooltip == "电池 62% · 使用电池 · 健康度 98% · 循环 120 次 · 约 215 分钟")

        let net = NetworkStat(totalRxBytes: 2_500_000_000, totalTxBytes: 500_000_000)
        #expect(net.totalsTooltip == "开机累计接收 2.5 GB · 发送 500.0 MB")

        let diskIo = DiskIoStat(totalReadBytes: 12_300_000_000, totalWriteBytes: 4_500_000_000)
        #expect(diskIo.totalsTooltip == "开机累计读取 12.3 GB · 写入 4.5 GB")
    }

    @Test func resultsSummaryFormatsPanelScopeAndLowerBoundClearly() {
        let partialPlan = Plan.fixture(
            panel: .quick,
            findings: [.fixture(id: "a"), .fixture(id: "b"), .fixture(id: "c")],
            selectedIDs: ["a", "b"],
            scan: .fixture(files: 1_166_615, elapsedMs: 5_300, isPartial: false, unreadableDirs: 11)
        )
        #expect(partialPlan.resultsHeroTitle == "至少可释放")
        #expect(partialPlan.resultsScopeBadge == "建议清理 2 / 3 项")
        #expect(partialPlan.resultsMetaCaption == "1,166,615 文件 · 5.3 秒 · 11 目录未计入")

        let fullSelectedPlan = Plan.fixture(
            panel: .standard,
            findings: [.fixture(id: "a"), .fixture(id: "b")],
            selectedIDs: ["a", "b"],
            scan: .fixture(files: 420, elapsedMs: 900, isPartial: false, unreadableDirs: 0)
        )
        #expect(fullSelectedPlan.resultsHeroTitle == "可释放")
        #expect(fullSelectedPlan.resultsScopeBadge == "建议清理 2 项")
        #expect(fullSelectedPlan.resultsMetaCaption == "420 文件 · 0.9 秒")

        let allFilteredPlan = Plan.fixture(
            panel: .delicate,
            findings: [.fixture(id: "a")],
            selectedIDs: [],
            scan: .fixture(files: 100, elapsedMs: 400, isPartial: true, unreadableDirs: 0)
        )
        #expect(allFilteredPlan.resultsHeroTitle == "可读范围内暂无建议清理项")
        #expect(allFilteredPlan.resultsScopeBadge == "共发现 1 项")
        #expect(allFilteredPlan.resultsMetaCaption == "100 文件 · 0.4 秒 · 按时限收尾")

        let emptyUnknownPlan = Plan.fixture(
            panel: .unknown,
            findings: [],
            selectedIDs: [],
            scan: .fixture(files: 10, elapsedMs: 100, isPartial: false, unreadableDirs: 0)
        )
        #expect(emptyUnknownPlan.resultsHeroTitle == "当前未发现可清理项")
        #expect(emptyUnknownPlan.resultsScopeBadge == nil)
    }

    /// 数量口径与眉题之间的中点由视图排版给出两侧等距，句子本身不带前导分隔与空格。
    ///
    /// 曾经写成 `"· 建议清理 2 项"`：中点左边是布局间距、右边还多一个空格宽度，
    /// 于是「至少可释放 · 建议清理」看上去中点永远偏左。中点挪成独立令牌后这条不再回退。
    @Test func scopeBadgeCarriesNoInlineSeparator() {
        let plan = Plan.fixture(
            panel: .standard,
            findings: [.fixture(id: "a"), .fixture(id: "b")],
            selectedIDs: ["a"],
            scan: .fixture(files: 420, elapsedMs: 900, isPartial: false, unreadableDirs: 0)
        )
        let badge = try! #require(plan.resultsScopeBadge)
        #expect(!badge.hasPrefix("·"))
        #expect(badge == badge.trimmingCharacters(in: .whitespaces))
        #expect(Plan.resultsMetaSeparator == "·")
    }
}
