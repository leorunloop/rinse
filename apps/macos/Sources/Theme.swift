import SwiftUI

/// 设计系统：一处定义，全局只用这里的值。
///
/// 方向：**深色仪器面板**——近黑中性色阶 + 唯一浅青强调色（对应图标 B 墨的「涟漪/水线」），
/// 语义色只在风险等级上出现。不用阴影，层级靠背景色阶；一个圆角（10）加一个药丸（6）。
enum Theme {
    // MARK: 中性色阶（同一冷色调，从背景到主文字）

    static let bg = Color(hex: 0x0E1113)
    static let surface = Color(hex: 0x161A1D)
    static let surfaceRaised = Color(hex: 0x1D2226)
    static let border = Color(hex: 0x272E33)
    static let textPrimary = Color(hex: 0xE8EDF0)
    static let textSecondary = Color(hex: 0x9AA6AD)
    static let textTertiary = Color(hex: 0x667177)

    // MARK: 强调色（唯一一个：浅青水线）

    static let accent = Color(hex: 0x6FD3C7)
    static let accentSubtle = Color(hex: 0x1B3230)

    // MARK: 语义色（只用于风险等级与错误）

    static let caution = Color(hex: 0xE0A54A)
    static let danger = Color(hex: 0xE06A5F)

    // MARK: 字号阶梯 12 / 15 / 19 / 24 / 44

    static let fontCaption = Font.system(size: 12, weight: .medium)
    static let fontBody = Font.system(size: 15, weight: .regular)
    static let fontTitle = Font.system(size: 19, weight: .semibold)
    static let fontSection = Font.system(size: 24, weight: .semibold)
    /// 展示级数字。刻意跳出 1.25 阶梯——一屏只允许一个这样大的东西。
    static let fontHero = Font.system(size: 44, weight: .semibold, design: .rounded)

    // MARK: 间距（4 / 8 / 12 / 16 / 24 / 32 / 48）

    static let space1: CGFloat = 4
    static let space2: CGFloat = 8
    static let space3: CGFloat = 12
    static let space4: CGFloat = 16
    static let space6: CGFloat = 24
    static let space8: CGFloat = 32
    static let space12: CGFloat = 48

    // MARK: 圆角（两个：大面 10 / 药丸 6）

    static let radiusSurface: CGFloat = 10
    static let radiusChip: CGFloat = 6
}

extension Color {
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0,
            opacity: 1.0
        )
    }
}

// MARK: - 复用组件

/// 卡片：背景色阶代替阴影，边框只用来分隔同色背景。
struct PanelSurface<Content: View>: View {
    var raised: Bool
    private let content: Content

    init(raised: Bool = false, @ViewBuilder content: () -> Content) {
        self.raised = raised
        self.content = content()
    }

    var body: some View {
        content
            .padding(Theme.space4)
            .background(raised ? Theme.surfaceRaised : Theme.surface)
            .clipShape(RoundedRectangle(cornerRadius: Theme.radiusSurface, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.radiusSurface, style: .continuous)
                    .strokeBorder(Theme.border, lineWidth: 1)
            )
    }
}

/// 风险徽标：唯一使用语义色的地方。
struct RiskChip: View {
    let risk: String

    private var label: String {
        switch risk {
        case "safe": return "安全"
        case "caution": return "谨慎"
        case "high": return "高危"
        default: return risk
        }
    }

    private var tint: Color {
        switch risk {
        case "safe": return Theme.textSecondary
        case "caution": return Theme.caution
        case "high": return Theme.danger
        default: return Theme.textTertiary
        }
    }

    var body: some View {
        Text(label)
            .font(Theme.fontCaption)
            .foregroundStyle(tint)
            .padding(.horizontal, Theme.space2)
            .padding(.vertical, 2)
            .background(tint.opacity(0.12))
            .clipShape(RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous))
            .frame(width: 44)
    }
}

/// 小标签。所有 label 都用它，保证字重与颜色一致。
struct MicroLabel: View {
    let text: String

    var body: some View {
        Text(text)
            .font(Theme.fontCaption)
            .foregroundStyle(Theme.textTertiary)
            .textCase(.uppercase)
            .tracking(0.6)
    }
}

// MARK: - 格式化

enum Format {
    /// 十进制单位（GB / MB / KB，1 GB = 10^9 B），与 CLI、Finder、活动监视器一致。
    /// JSON 里的字节数不变，这里只决定展示；`ByteCountFormatter` 会跟随系统区域设置，
    /// 口径不固定，所以自己格式化。一位小数足够，再多是虚假精确。
    static func bytes(_ value: UInt64) -> String {
        let gb = 1_000_000_000.0
        let mb = 1_000_000.0
        let kb = 1_000.0
        let raw = Double(value)
        if raw >= gb { return String(format: "%.1f GB", raw / gb) }
        if raw >= mb { return String(format: "%.1f MB", raw / mb) }
        if raw >= kb { return String(format: "%.1f KB", raw / kb) }
        return "\(value) B"
    }

    /// 整数百分比：空间/内存占用的主读数用，0.1% 的差别在这里没有意义。
    static func percent(_ value: Double) -> String {
        String(format: "%.0f%%", value)
    }

    /// 一位小数百分比：CPU 的量化步进约 0.1%（100 Hz tick），整数会把跳动抹平。
    static func percent1(_ value: Double) -> String {
        String(format: "%.1f%%", value)
    }

    static func age(days: Int?) -> String {
        guard let days else { return "—" }
        switch days {
        case 0: return "今天"
        case 1: return "1 天前"
        default: return "\(days) 天前"
        }
    }

    static func count(_ value: UInt64) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        return formatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }
}