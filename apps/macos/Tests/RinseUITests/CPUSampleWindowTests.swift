import Testing

@testable import RinseContract
@testable import RinseUI

/// CPU 读数的滑动平均。
@Suite struct CPUSampleWindowTests {
    @Test func anEmptyWindowHasNoAverage() {
        #expect(CPUSampleWindow().average == nil)
    }

    @Test func aSingleSampleIsReportedAsIs() throws {
        var window = CPUSampleWindow()
        window.append(.fixture(user: 25, system: 15))

        let average = try #require(window.average)

        #expect(average.usagePercent == 40)
        #expect(average.systemPercent == 15)
        #expect(average.userPercent == 25)
        #expect(average.idlePercent == 60)
        #expect(average.coveredSeconds == 1)
    }

    @Test func niceTimeIsShownAsPartOfUserTime() throws {
        var window = CPUSampleWindow()
        window.append(.fixture(user: 20, system: 10, nice: 5))

        let average = try #require(window.average)

        #expect(average.userPercent == 25)
        #expect(average.usagePercent == 35)
    }

    @Test func onlyTheMostRecentSamplesAreKept() throws {
        var window = CPUSampleWindow()
        for user in [90.0, 10, 20, 30] {
            window.append(.fixture(user: user))
        }

        // 90 已经被挤出去。
        #expect(try #require(window.average).usagePercent == 20)
    }

    @Test func coveredTimeIsTheSumOfTheActualWindows() throws {
        var window = CPUSampleWindow()
        window.append(.fixture(user: 10, windowMs: 1100))
        window.append(.fixture(user: 10, windowMs: 1400))

        #expect(try #require(window.average).coveredSeconds == 3, "2.5 秒按四舍五入写成 3")
    }

    @Test func coveredTimeIsNeverReportedAsZero() throws {
        var window = CPUSampleWindow()
        window.append(.fixture(user: 10, windowMs: 400))

        #expect(try #require(window.average).coveredSeconds == 1)
    }

    @Test func clearingStartsTheAverageOver() throws {
        var window = CPUSampleWindow()
        window.append(.fixture(user: 80))
        window.removeAll()
        #expect(window.average == nil)

        window.append(.fixture(user: 10))
        #expect(try #require(window.average).usagePercent == 10)
    }
}
