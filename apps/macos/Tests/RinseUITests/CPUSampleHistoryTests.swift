import Testing

@testable import RinseContract
@testable import RinseUI

/// 60 秒 CPU 趋势历史：滚动上限、覆盖秒数与清空恢复。
@Suite struct CPUSampleHistoryTests {
    @Test func emptyHistoryHasZeroCoverageAndIsNotFull() {
        let history = CPUSampleHistory()

        #expect(history.isEmpty)
        #expect(!history.isFull)
        #expect(history.count == 0)
        #expect(history.coveredSeconds == 0)
        #expect(history.usagePercents.isEmpty)
    }

    @Test func historyCapsAtSixtySamplesAndEvictsOldest() {
        var history = CPUSampleHistory()
        for index in 1...65 {
            history.append(.fixture(user: Double(index), windowMs: 1_000))
        }

        #expect(history.count == CPUSampleHistory.capacity)
        #expect(history.isFull)
        #expect(history.coveredSeconds == 60)
        #expect(history.usagePercents.first == 6)
        #expect(history.usagePercents.last == 65)
    }

    @Test func coveredSecondsReflectsActualWindowSumWithMinimumOfOne() {
        var history = CPUSampleHistory()
        history.append(.fixture(user: 10, windowMs: 400))
        #expect(history.coveredSeconds == 1)

        history.append(.fixture(user: 20, windowMs: 1_400))
        #expect(history.coveredSeconds == 2)
    }

    @Test func clearingResetsHistoryToZeroAndStartsFresh() {
        var history = CPUSampleHistory()
        for _ in 0..<60 {
            history.append(.fixture(user: 25, windowMs: 1_000))
        }
        #expect(history.isFull)

        history.removeAll()
        #expect(history.isEmpty)
        #expect(!history.isFull)
        #expect(history.coveredSeconds == 0)

        history.append(.fixture(user: 12, windowMs: 1_000))
        #expect(history.count == 1)
        #expect(history.coveredSeconds == 1)
        #expect(history.usagePercents == [12])
    }
}
