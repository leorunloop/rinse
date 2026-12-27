import SwiftUI

/// 统一陶瓷浮卡外观：暖白纯色面 + 连续圆角 + 增强对比度感知微边 + 可选轻量漫射投影。
extension View {
    func cardChrome(
        fill: Color = Theme.surface,
        isHovered: Bool = false,
        cornerRadius: CGFloat = Theme.radiusCard,
        showsShadow: Bool = true
    ) -> some View {
        modifier(
            CardChromeModifier(
                fill: fill,
                isHovered: isHovered,
                cornerRadius: cornerRadius,
                showsShadow: showsShadow
            )
        )
    }
}

private struct CardChromeModifier: ViewModifier {
    let fill: Color
    let isHovered: Bool
    let cornerRadius: CGFloat
    let showsShadow: Bool
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .clipShape(shape)
            .background {
                shape
                    .fill(fill)
                    .shadow(
                        color: showsShadow
                            ? (isHovered ? Theme.cardShadowHover : Theme.cardShadow)
                            : .clear,
                        radius: showsShadow ? Theme.cardShadowRadius : 0,
                        x: 0,
                        y: showsShadow ? Theme.cardShadowY : 0
                    )
            }
            .overlay {
                shape.strokeBorder(
                    Theme.cardBorder(for: contrast, isHovered: isHovered),
                    lineWidth: Theme.hairlineWidth
                )
            }
    }
}

/// 统一纯白浮起 Bento 容器：极淡半透明微边 + 大半径漫射轻影，可选悬停轻抬感并遵循减弱动态效果。
struct BentoCard<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false
    @ObserveInjection private var inject

    let padding: CGFloat
    let isInteractive: Bool
    @ViewBuilder let content: () -> Content

    init(
        padding: CGFloat = Theme.spacing20,
        isInteractive: Bool = false,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.padding = padding
        self.isInteractive = isInteractive
        self.content = content
    }

    var body: some View {
        let showsHover = isInteractive && isHovered

        content()
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(padding)
            .cardChrome(isHovered: showsHover)
            .onReliableHover { hovering in
                if isInteractive { isHovered = hovering }
            }
            .onDisappear { isHovered = false }
            .animation(reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration), value: showsHover)
            .enableInjection()
    }
}
