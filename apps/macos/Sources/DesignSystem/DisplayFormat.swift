import Foundation

/// 界面上数字的写法。
///
/// 字节用十进制单位（1 GB = 10^9 B）、一位小数，与命令行输出、Finder、活动监视器一致；
/// 契约里的字节数不变，这里只决定展示。规则与 Rust 侧的 `rinse_core::text` 相同。
enum DisplayFormat {
    private static let bytesPerKB: UInt64 = 1_000
    private static let bytesPerMB: UInt64 = 1_000_000
    private static let bytesPerGB: UInt64 = 1_000_000_000
    /// 从这个值起，按一位小数写成 KB 会进位成 `1000.0 KB`，改用 MB。
    private static let kbRolloverBytes: UInt64 = 999_950
    /// 从这个值起，按一位小数写成 MB 会进位成 `1000.0 MB`，改用 GB。
    private static let mbRolloverBytes: UInt64 = 999_950_000

    /// 自适应单位（B / KB / MB / GB），一位小数；不足 1 KB 时写整数字节。
    ///
    /// 不用 `ByteCountFormatter`：它的单位与小数位跟随系统区域设置，口径不固定。
    static func byteCount(_ bytes: UInt64) -> String {
        if bytes < bytesPerKB { return "\(bytes) B" }
        if bytes < kbRolloverBytes { return scaled(bytes, by: bytesPerKB, unit: "KB") }
        if bytes < mbRolloverBytes { return scaled(bytes, by: bytesPerMB, unit: "MB") }
        return scaled(bytes, by: bytesPerGB, unit: "GB")
    }

    /// 百分比，一位小数。入参已经是 0–100 的百分数。
    static func percent(_ value: Double) -> String {
        String(format: "%.1f%%", value)
    }

    /// 距最后一次变动多久；不知道时显示「—」。
    static func age(days: Int?) -> String {
        guard let days else { return "—" }
        return days == 0 ? "今天" : "\(days) 天前"
    }

    /// 带千位分隔符的整数。
    static func groupedCount(_ value: UInt64) -> String {
        value.formatted(.number.grouping(.automatic))
    }

    private static func scaled(_ bytes: UInt64, by bytesPerUnit: UInt64, unit: String) -> String {
        String(format: "%.1f %@", Double(bytes) / Double(bytesPerUnit), unit)
    }
}
