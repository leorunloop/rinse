import SwiftUI

// 跨页面复用的小组件。按「长什么样」命名，不按「用在哪」命名。

/// 「面」的外观：背景色阶 + 圆角 + 描边。层级靠背景色阶，不用阴影。
private struct SurfaceChrome: ViewModifier {
    let background: Color

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.radiusSurface, style: .continuous)
        content
            .background(background)
            .clipShape(shape)
            .overlay(shape.strokeBorder(Theme.border, lineWidth: Theme.hairlineWidth))
    }
}

extension View {
    /// 套上「面」的外观。
    func surfaceChrome(background: Color = Theme.surface) -> some View {
        modifier(SurfaceChrome(background: background))
    }
}

/// 卡片：带内边距的「面」。
struct PanelSurface<Content: View>: View {
    private let isRaised: Bool
    private let content: Content

    /// 创建一张卡片。
    ///
    /// - Parameters:
    ///   - isRaised: 用高一级的背景色阶，给需要从同级卡片里突出的内容。
    ///   - content: 卡片里的内容。
    init(isRaised: Bool = false, @ViewBuilder content: () -> Content) {
        self.isRaised = isRaised
        self.content = content()
    }

    var body: some View {
        content
            .padding(Theme.spacing16)
            .surfaceChrome(background: isRaised ? Theme.surfaceRaised : Theme.surface)
    }
}

/// 一根发丝线分隔。
struct Hairline: View {
    var axis: Axis = .horizontal
    var color: Color = Theme.border

    var body: some View {
        switch axis {
        case .horizontal: Rectangle().fill(color).frame(height: Theme.hairlineWidth)
        case .vertical: Rectangle().fill(color).frame(width: Theme.hairlineWidth)
        }
    }
}

/// 状态圆点。
struct StatusDot: View {
    let color: Color
    var diameter: CGFloat = 5

    var body: some View {
        Circle().fill(color).frame(width: diameter, height: diameter)
    }
}

/// 风险徽标：全界面唯一使用语义色的地方。
struct RiskChip: View {
    /// 徽标的固定宽度；结果表的表头用同一个值对齐。
    static let width: CGFloat = 44

    let risk: Risk

    private var tint: Color {
        switch risk {
        // 「安全」用中性色：强调色留给主操作，不被每一行稀释。
        case .safe: return Theme.textSecondary
        case .caution: return Theme.caution
        case .high: return Theme.danger
        case .unknown: return Theme.textTertiary
        }
    }

    var body: some View {
        Text(risk.label)
            .font(Theme.fontCaption)
            .foregroundStyle(tint)
            .padding(.horizontal, Theme.spacing8)
            .padding(.vertical, 2)
            .background(tint.opacity(0.12))
            .clipShape(RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous))
            .frame(width: Self.width)
    }
}

/// 小标签：卡片里的栏目名。
struct MicroLabel: View {
    let text: String

    var body: some View {
        Text(text)
            .font(Theme.fontCaption)
            .foregroundStyle(Theme.textTertiary)
            .tracking(0.6)
    }
}

/// 占满可用空间、居中显示的一段说明：空态、加载中、出错时用。
struct CenteredMessage<Icon: View, Accessory: View>: View {
    private let title: String
    private let detail: String
    private let icon: Icon
    private let accessory: Accessory

    /// - Parameters:
    ///   - title: 一句话说明当前状态。
    ///   - detail: 补充说明：为什么是这样、接下来可以做什么。
    ///   - icon: 标题上方的图标或进度指示。
    ///   - accessory: 说明下方的操作（例如「重试」按钮）。
    init(
        title: String,
        detail: String,
        @ViewBuilder icon: () -> Icon,
        @ViewBuilder accessory: () -> Accessory = { EmptyView() }
    ) {
        self.title = title
        self.detail = detail
        self.icon = icon()
        self.accessory = accessory()
    }

    var body: some View {
        VStack(spacing: Theme.spacing8) {
            icon
            Text(title)
                .font(Theme.fontBody)
                .foregroundStyle(Theme.textPrimary)
            Text(detail)
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textTertiary)
                .multilineTextAlignment(.center)
            accessory
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
