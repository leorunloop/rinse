import Foundation

/// 界面上数字与路径的写法。
///
/// 字节用十进制单位（1 GB = 10^9 B）、一位小数，与命令行输出、Finder、活动监视器一致；
/// 契约里的字节数不变，这里只决定展示。字节与百分比的规则和 Rust 侧的 `rinse_core::text` 相同，
/// 两边用同一份用例核对：`crates/rinse-core/tests/fixtures/wording.json`。
enum DisplayFormat {
    /// 没有数值可显示时的占位。
    ///
    /// `null` 是「没有」，不是 0，界面不拿 0 或 0% 冒充；含义相同的占位只在这里定义一份。
    static let unavailable = "—"

    private static let bytesPerKB: UInt64 = 1_000
    private static let bytesPerMB: UInt64 = 1_000_000
    private static let bytesPerGB: UInt64 = 1_000_000_000
    /// 从这个值起，按一位小数写成 KB 会进位成 `1000.0 KB`，改用 MB。
    private static let kbRolloverBytes: UInt64 = 999_950
    /// 从这个值起，按一位小数写成 MB 会进位成 `1000.0 MB`，改用 GB。
    private static let mbRolloverBytes: UInt64 = 999_950_000

    /// 千位分隔固定用英文逗号，不随系统区域设置变化。
    private static let groupingLocale = Locale(identifier: "en_US")

    /// 自适应单位（B / KB / MB / GB），一位小数；不足 1 KB 时写整数字节。
    ///
    /// 不用 `ByteCountFormatter`：它的单位与小数位跟随系统区域设置，口径不固定。
    static func byteCount(_ bytes: UInt64) -> String {
        if bytes < bytesPerKB { return "\(bytes) B" }
        if bytes < kbRolloverBytes { return scaled(bytes, by: bytesPerKB, unit: "KB") }
        if bytes < mbRolloverBytes { return scaled(bytes, by: bytesPerMB, unit: "MB") }
        return scaled(bytes, by: bytesPerGB, unit: "GB")
    }

    /// 百分比，一位小数。入参已经是 0–100 的百分数，不是 0–1 的比例。
    static func percent(_ value: Double) -> String {
        "\(oneDecimal(value))%"
    }

    /// 一位小数，不带单位。
    static func oneDecimal(_ value: Double) -> String {
        String(format: "%.1f", value)
    }

    /// 距最后一次变动多久。
    ///
    /// 取值缺失（`age_days` 为 `null`）时用 `unavailable` 占位：界面上所有「读不到」的位置写法一致，
    /// 缺失既不当成 0 天也不留空。
    /// 命令行同一列写的是「时间未知」，因为那张表里没有别的列能说明这一格为什么空着，而
    /// 「最近变动」的列宽本来就是按这句话排的（`crates/rinse-cli/src/render/plan.rs` 的 `AGE_COLUMNS`）。
    /// 两侧取值不同是刻意的：`crates/rinse-core/tests/fixtures/wording.json` 的 `age` 一节把
    /// `cli` 与 `ui` 记在一起，任一侧单独改动都会让那一侧的用例失败。
    static func age(days: UInt64?) -> String {
        guard let days else { return unavailable }
        return days == 0 ? "今天" : "\(days) 天前"
    }

    /// 带千位分隔符的整数。
    static func groupedCount(_ value: UInt64) -> String {
        value.formatted(.number.grouping(.automatic).locale(groupingLocale))
    }

    /// 以秒为单位的时长，一位小数。
    static func seconds(milliseconds: UInt64) -> String {
        "\(oneDecimal(Double(milliseconds) / 1000)) 秒"
    }

    /// 路径的短写法：去掉扫描根与 `Library/` 前缀，只留有信息量的部分。
    ///
    /// 不在 `home` 之内的路径原样返回。
    static func shortPath(_ path: String, home: String) -> String {
        let homePrefix = home.hasSuffix("/") ? home : home + "/"
        guard path.hasPrefix(homePrefix) else { return path }
        let relative = path.dropFirst(homePrefix.count)
        let libraryPrefix = "Library/"
        return String(relative.hasPrefix(libraryPrefix) ? relative.dropFirst(libraryPrefix.count) : relative)
    }

    private static func scaled(_ bytes: UInt64, by bytesPerUnit: UInt64, unit: String) -> String {
        "\(oneDecimal(Double(bytes) / Double(bytesPerUnit))) \(unit)"
    }
}
