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
}
