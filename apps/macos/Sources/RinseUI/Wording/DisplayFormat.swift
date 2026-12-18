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
        let parts = byteParts(bytes)
        return "\(parts.value) \(parts.unit)"
    }

    /// 拆出数值与单位，供主角数字和跨单位对齐的读数行分别排版。
    ///
    /// 与 ``byteCount(_:)`` 共用十进制 10^9 与进位边界，确保两侧展示口径完全一致。
    static func byteParts(_ bytes: UInt64) -> (value: String, unit: String) {
        if bytes < bytesPerKB { return ("\(bytes)", "B") }
        if bytes < kbRolloverBytes { return (oneDecimal(Double(bytes) / Double(bytesPerKB)), "KB") }
        if bytes < mbRolloverBytes { return (oneDecimal(Double(bytes) / Double(bytesPerMB)), "MB") }
        return (oneDecimal(Double(bytes) / Double(bytesPerGB)), "GB")
    }

    /// 速率格式（`B/s` / `KB/s` / `MB/s` / `GB/s`）；为 `nil` 时返回 `unavailable`。
    static func byteRate(_ bytesPerSecond: UInt64?) -> String {
        guard let bytesPerSecond else { return unavailable }
        return "\(byteCount(bytesPerSecond))/s"
    }

    /// 速率拆出数值与单位（`MB/s` 等）；为 `nil` 时返回 `unavailable` 与空单位。
    static func byteRateParts(_ bytesPerSecond: UInt64?) -> (value: String, unit: String) {
        guard let bytesPerSecond else { return (unavailable, "") }
        let parts = byteParts(bytesPerSecond)
        return (parts.value, "\(parts.unit)/s")
    }

    /// 系统运行时长（如 `1 天 4 时` / `20 时 04 分` / `18 分`）；为 `nil` 时返回 `unavailable`。
    static func uptime(_ seconds: UInt64?) -> String {
        guard let seconds else { return unavailable }
        let totalMinutes = seconds / 60
        let days = totalMinutes / (60 * 24)
        let hours = (totalMinutes % (60 * 24)) / 60
        let minutes = totalMinutes % 60
        if days > 0 {
            return "\(days) 天 \(hours) 时"
        }
        if hours > 0 {
            return String(format: "%d 时 %02d 分", hours, minutes)
        }
        return "\(max(1, minutes)) 分"
    }

    /// 散热热状态中文名。
    static func thermalLabel(_ state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: return "正常"
        case .fair: return "温热"
        case .serious: return "偏烫"
        case .critical: return "过热"
        @unknown default: return unavailable
        }
    }

    /// 百分比，一位小数。入参已经是 0–100 的百分数，不是 0–1 的比例。
    static func percent(_ value: Double) -> String {
        "\(oneDecimal(value))%"
    }

    /// 本地时钟 `HH:mm:ss`；当 `unixSeconds == 0`（取不到时钟）时返回 ``unavailable``，绝不显示 1970。
    static func clockTime(unixSeconds: UInt64, timeZone: TimeZone = .current) -> String {
        guard unixSeconds > 0 else { return unavailable }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let date = Date(timeIntervalSince1970: TimeInterval(unixSeconds))
        let components = calendar.dateComponents([.hour, .minute, .second], from: date)
        guard let hour = components.hour, let minute = components.minute, let second = components.second else {
            return unavailable
        }
        return String(format: "%02d:%02d:%02d", hour, minute, second)
    }

    /// 本地时钟短格式 `HH:mm`；当 `unixSeconds == 0` 时返回 ``unavailable``。
    static func shortClockTime(unixSeconds: UInt64, timeZone: TimeZone = .current) -> String {
        guard unixSeconds > 0 else { return unavailable }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let date = Date(timeIntervalSince1970: TimeInterval(unixSeconds))
        let components = calendar.dateComponents([.hour, .minute], from: date)
        guard let hour = components.hour, let minute = components.minute else {
            return unavailable
        }
        return String(format: "%02d:%02d", hour, minute)
    }

    /// 本地日期时间 `yyyy-MM-dd HH:mm:ss`；当 `unixSeconds == 0`（取不到时钟）时返回 ``unavailable``。
    static func dateTime(unixSeconds: UInt64, timeZone: TimeZone = .current) -> String {
        guard unixSeconds > 0 else { return unavailable }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let date = Date(timeIntervalSince1970: TimeInterval(unixSeconds))
        let components = calendar.dateComponents(
            [.year, .month, .day, .hour, .minute, .second],
            from: date
        )
        guard
            let year = components.year,
            let month = components.month,
            let day = components.day,
            let hour = components.hour,
            let minute = components.minute,
            let second = components.second
        else {
            return unavailable
        }
        return String(format: "%04d-%02d-%02d %02d:%02d:%02d", year, month, day, hour, minute, second)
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

    /// 实时流逝计时（`MM:SS`；满 1 小时为 `H:MM:SS`）。
    static func elapsedClock(seconds: Int) -> String {
        let clamped = max(0, seconds)
        let hours = clamped / 3_600
        let minutes = (clamped % 3_600) / 60
        let secs = clamped % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%02d:%02d", minutes, secs)
    }

    /// 精细实时计时（`MM:SS.t`；满 1 小时为 `H:MM:SS.t`），用于扫描页等宽计时器。
    static func elapsedPreciseClock(milliseconds: UInt64) -> String {
        let totalTenths = milliseconds / 100
        let tenths = totalTenths % 10
        let totalSeconds = totalTenths / 10
        let hours = totalSeconds / 3_600
        let minutes = (totalSeconds % 3_600) / 60
        let secs = totalSeconds % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d.%d", hours, minutes, secs, tenths)
        }
        return String(format: "%02d:%02d.%d", minutes, secs, tenths)
    }

    /// 将当前用户主目录前缀折叠为 `~`，避免在界面裸露用户名并留出更多深层路径宽度。
    static func abbreviatedHomePath(_ path: String, home: String = NSHomeDirectory()) -> String {
        guard !home.isEmpty else { return path }
        let normalizedHome = home.hasSuffix("/") ? String(home.dropLast()) : home
        if path == normalizedHome {
            return "~"
        }
        let prefix = normalizedHome + "/"
        guard path.hasPrefix(prefix) else { return path }
        return "~/" + path.dropFirst(prefix.count)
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
}
