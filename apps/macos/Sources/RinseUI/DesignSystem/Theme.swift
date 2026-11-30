import SwiftUI

/// 设计令牌：颜色、字体、字距、间距、圆角、线宽、不透明度一处定义，视图里不直接写这些数值。
///
/// 方向：**深色仪器面板**——近黑中性色阶 + 唯一浅青强调色，语义色只在风险等级与错误上出现。
/// 不用阴影，层级靠背景色阶。
///
/// 命名：要么是角色（`surface`、`accent`），要么名字里的数字就是取值（`spacing12` 是 12 点）。
/// 只属于某一个视图的版面尺寸（列宽、面板宽度）不放这里，由那个视图自己命名。
enum Theme {
    // MARK: 中性色阶（同一冷色调，从背景到主文字）

    static let background = Color(hex: 0x0E1113)
    static let surface = Color(hex: 0x161A1D)
    static let surfaceRaised = Color(hex: 0x1D2226)
    static let border = Color(hex: 0x272E33)
    /// 表格行之间的分隔线：比「面」的描边再退一级。
    static let borderSubtle = border.opacity(0.55)
    static let textPrimary = Color(hex: 0xE8EDF0)
    static let textSecondary = Color(hex: 0x9AA6AD)
    static let textTertiary = Color(hex: 0x667177)

    // MARK: 强调色（唯一一个：只给主操作、hero 数字、已入选标记）

    static let accent = Color(hex: 0x6FD3C7)
    static let accentSubtle = Color(hex: 0x1B3230)

    // MARK: 语义色（只用于风险等级与错误）

    static let caution = Color(hex: 0xE0A54A)
    static let danger = Color(hex: 0xE06A5F)

    // MARK: 字体

    static let fontCaption = Font.system(size: 12, weight: .medium)
    static let fontBody = Font.system(size: 15, weight: .regular)
    static let fontTitle = Font.system(size: 19, weight: .semibold)
    /// 展示级数字。刻意跳出阶梯——一屏只允许一个这样大的东西。
    static let fontHero = Font.system(size: 44, weight: .semibold, design: .rounded)
    /// 读数与表格里的数字：等宽，小数点才能纵向对齐。
    static let fontReadout = Font.system(size: 15, weight: .medium, design: .monospaced)
    static let fontTableNumber = Font.system(size: 13, design: .monospaced)
    /// 主操作按钮上的字。
    static let fontAction = Font.system(size: 13, weight: .semibold)
    /// 标签旁的小图标（ⓘ）。
    static let fontInlineIcon = Font.system(size: 11)
    /// 空态、出错说明上方的图标。
    static let fontMessageIcon = Font.system(size: 22)

    // MARK: 字距

    /// 顶栏的产品名。
    static let trackingWordmark: CGFloat = 3
    /// 卡片里的栏目名。
    static let trackingLabel: CGFloat = 0.6

    // MARK: 间距（名字里的数字就是点数）

    static let spacing2: CGFloat = 2
    static let spacing4: CGFloat = 4
    static let spacing8: CGFloat = 8
    static let spacing12: CGFloat = 12
    static let spacing16: CGFloat = 16
    static let spacing24: CGFloat = 24
    static let spacing32: CGFloat = 32

    // MARK: 圆角与线宽

    /// 卡片、分段控件这类「面」。
    static let radiusSurface: CGFloat = 10
    /// 徽标、按钮这类小元素。
    static let radiusChip: CGFloat = 6
    static let hairlineWidth: CGFloat = 1

    // MARK: 不透明度

    /// 主操作按钮被按下时。
    static let pressedOpacity = 0.75
    /// 徽标的底：在语义色上取很淡的一层。
    static let tintFillOpacity = 0.12
}

extension Color {
    /// 由 `0xRRGGBB` 构造不透明的 sRGB 颜色。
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
