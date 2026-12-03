import Foundation
import Testing

@testable import RinseUI

/// 数字与路径的写法。字节与百分比另有一组与 Rust 侧共用的用例，见 `SharedWordingTests`。
@Suite struct DisplayFormatTests {
    // 这里的占位写成字面量而不是引用 `DisplayFormat.unavailable`：断言值要是独立写下的，
    // 否则「缺失时显示占位」就退化成 `f(x) == f(x)`。跨语言的取值由 `SharedWordingTests`
    // 对着 `crates/rinse-core/tests/fixtures/wording.json` 核对。
    @Test(arguments: [
        (UInt64?.none, "—"),
        (UInt64?.some(0), "今天"),
        (UInt64?.some(1), "1 天前"),
        (UInt64?.some(45), "45 天前"),
    ])
    func ageReadsNaturally(days: UInt64?, expected: String) {
        #expect(DisplayFormat.age(days: days) == expected, "age_days = \(days.map(String.init) ?? "null")")
    }

    @Test(arguments: [
        (UInt64(0), "0"),
        (UInt64(999), "999"),
        (UInt64(1000), "1,000"),
        (UInt64(1_051_788), "1,051,788"),
    ])
    func countsAreGroupedByThousands(value: UInt64, expected: String) {
        #expect(DisplayFormat.groupedCount(value) == expected)
    }

    @Test(arguments: [
        (UInt64(0), "0.0 秒"),
        (UInt64(7_849), "7.8 秒"),
        (UInt64(60_000), "60.0 秒"),
    ])
    func durationsAreWrittenInSecondsWithOneDecimal(milliseconds: UInt64, expected: String) {
        #expect(DisplayFormat.seconds(milliseconds: milliseconds) == expected)
    }

    @Test(arguments: [
        ("/Users/alice/Library/Caches/Google", "Caches/Google"),
        ("/Users/alice/.npm/_cacache", ".npm/_cacache"),
        // 不在扫描根之内的路径原样显示。
        ("/Users/alicia/Library/Caches/Google", "/Users/alicia/Library/Caches/Google"),
        ("/private/var/tmp/cache", "/private/var/tmp/cache"),
        // 只去掉开头的那一个 `Library/`。
        ("/Users/alice/Library/Library/x", "Library/x"),
        ("/Users/alice/Projects/Library/x", "Projects/Library/x"),
    ])
    func pathsAreShortenedRelativeToTheScanRoot(path: String, expected: String) {
        #expect(DisplayFormat.shortPath(path, home: "/Users/alice") == expected)
    }

    @Test func aTrailingSlashOnTheScanRootMakesNoDifference() {
        #expect(DisplayFormat.shortPath("/Users/alice/Library/Logs/x", home: "/Users/alice/") == "Logs/x")
    }

    @Test(arguments: [
        (UInt64(0), "0", "B"),
        (UInt64(999), "999", "B"),
        (UInt64(1_000), "1.0", "KB"),
        (UInt64(999_949), "999.9", "KB"),
        (UInt64(999_950), "1.0", "MB"),
        (UInt64(999_949_999), "999.9", "MB"),
        (UInt64(999_950_000), "1.0", "GB"),
        (UInt64(610_800_000_000), "610.8", "GB"),
    ])
    func bytePartsSplitValueAndUnitAtDecimalBoundaries(bytes: UInt64, expectedValue: String, expectedUnit: String) {
        let parts = DisplayFormat.byteParts(bytes)
        #expect(parts.value == expectedValue)
        #expect(parts.unit == expectedUnit)
        #expect(DisplayFormat.byteCount(bytes) == "\(expectedValue) \(expectedUnit)")
    }

    @Test func clockTimeNeverShowsEpochForZeroTimestamp() throws {
        let utc = try #require(TimeZone(secondsFromGMT: 0))
        #expect(DisplayFormat.clockTime(unixSeconds: 0, timeZone: utc) == "—")
        #expect(DisplayFormat.shortClockTime(unixSeconds: 0, timeZone: utc) == "—")
        #expect(DisplayFormat.dateTime(unixSeconds: 0, timeZone: utc) == "—")
    }

    @Test func clockTimeFormatsUnixSecondsInGivenTimeZone() throws {
        let utc = try #require(TimeZone(secondsFromGMT: 0))
        let plus8 = try #require(TimeZone(secondsFromGMT: 8 * 3_600))

        // 1970-01-01 01:02:03 UTC -> 09:02:03 UTC+8
        #expect(DisplayFormat.clockTime(unixSeconds: 3_723, timeZone: utc) == "01:02:03")
        #expect(DisplayFormat.clockTime(unixSeconds: 3_723, timeZone: plus8) == "09:02:03")
        #expect(DisplayFormat.shortClockTime(unixSeconds: 3_723, timeZone: utc) == "01:02")
        #expect(DisplayFormat.shortClockTime(unixSeconds: 3_723, timeZone: plus8) == "09:02")
        #expect(DisplayFormat.dateTime(unixSeconds: 86_523, timeZone: utc) == "1970-01-02 00:02:03")
        #expect(DisplayFormat.dateTime(unixSeconds: 86_523, timeZone: plus8) == "1970-01-02 08:02:03")
    }

    @Test func byteRateAndUptimeFormatHonestValues() {
        #expect(DisplayFormat.byteRate(nil) == "—")
        #expect(DisplayFormat.byteRate(2_450_000) == "2.5 MB/s")
        #expect(DisplayFormat.byteRateParts(nil) == ("—", ""))
        #expect(DisplayFormat.byteRateParts(512_000) == ("512.0", "KB/s"))

        #expect(DisplayFormat.uptime(nil) == "—")
        #expect(DisplayFormat.uptime(180) == "3 分")
        #expect(DisplayFormat.uptime(72_240) == "20 时 04 分")
        #expect(DisplayFormat.uptime(90_000) == "1 天 1 时")
    }

    @Test(arguments: [
        (-5, "00:00"),
        (0, "00:00"),
        (4, "00:04"),
        (65, "01:05"),
        (3_661, "1:01:01"),
    ])
    func elapsedClockFormatsSecondsDeterministically(seconds: Int, expected: String) {
        #expect(DisplayFormat.elapsedClock(seconds: seconds) == expected)
    }
}
