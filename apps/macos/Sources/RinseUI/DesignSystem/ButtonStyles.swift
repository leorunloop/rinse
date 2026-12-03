import SwiftUI

/// 主操作按钮：实心强调色。一屏只有一个；悬停微降不透明度、按下与禁用走统一令牌。
struct PrimaryButtonStyle: ButtonStyle {
    private static let hoverOpacity = 0.9

    var isCapsule = false
    var hasGlow = false
    var horizontalPadding: CGFloat = Theme.spacing16
    var verticalPadding: CGFloat = Theme.spacing8

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        let fillOpacity: Double =
            if configuration.isPressed {
                Theme.pressedOpacity
            } else if isHovered && isEnabled {
                Self.hoverOpacity
            } else {
                1
            }

        let buttonFill = LinearGradient(
            colors: [
                Theme.accent.opacity(fillOpacity * Theme.buttonGradientTopOpacity),
                Theme.accent.opacity(fillOpacity),
            ],
            startPoint: .top,
            endPoint: .bottom
        )

        let content = configuration.label
            .font(Theme.fontAction)
            .foregroundStyle(Theme.onAccent)
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, verticalPadding)
            .background(buttonFill)
            .overlay(alignment: .top) {
                Rectangle()
                    .fill(Theme.topInnerHighlight)
                    .frame(height: Theme.hairlineWidth)
            }

        Group {
            if isCapsule {
                content.clipShape(Capsule())
            } else {
                content.clipShape(RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous))
            }
        }
        .shadow(
            color: (hasGlow && isEnabled) ? Theme.accent.opacity(Theme.accentGlowOpacity) : .clear,
            radius: Theme.accentGlowRadius,
            x: 0,
            y: Theme.accentGlowY
        )
        .scaleEffect(configuration.isPressed && isEnabled && !reduceMotion ? Theme.buttonPressedScale : 1)
        .opacity(isEnabled ? 1 : Theme.disabledOpacity)
        .animation(
            reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration),
            value: isHovered
        )
        .animation(
            reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration),
            value: configuration.isPressed
        )
        .onHover { hovering in
            isHovered = hovering
        }
    }
}

/// 白底微浮胶囊次按钮：与纯白卡片同材质的次操作，靠描边与轻投影浮起，不抢主按钮。
///
/// `GhostButtonStyle` 是透明线框，落在暖纸底上够用；但扫描结果页这颗按钮紧邻下方纯白卡片，
/// 透明底会显得单薄、与卡片的器物语言脱节，所以这里给它「白面 + 微边 + 轻影」三层。
struct CapsuleSecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        let isActive = isHovered && isEnabled

        configuration.label
            .font(Theme.fontCaption)
            .foregroundStyle(isActive ? Theme.textPrimary : Theme.textSecondary)
            .padding(.horizontal, Theme.spacing12)
            .padding(.vertical, Theme.spacing6)
            .background(Theme.surface, in: Capsule())
            .overlay(
                Capsule().strokeBorder(
                    Theme.cardBorder(for: contrast, isHovered: isActive),
                    lineWidth: Theme.hairlineWidth
                )
            )
            .shadow(
                color: isActive ? Theme.cardShadowHover : Theme.cardShadow,
                radius: Theme.segmentedShadowRadius,
                x: 0,
                y: Theme.segmentedShadowY
            )
            .scaleEffect(configuration.isPressed && isEnabled && !reduceMotion ? Theme.buttonPressedScale : 1)
            .opacity(isEnabled ? (configuration.isPressed ? Theme.pressedOpacity : 1) : Theme.disabledOpacity)
            .animation(
                reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration),
                value: isHovered
            )
            .animation(
                reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration),
                value: configuration.isPressed
            )
            .onHover { hovering in
                isHovered = hovering
            }
    }
}

/// 次要操作按钮：只有描边，悬停抬升、按下填充、禁用降不透明度。
struct GhostButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous)
        let backgroundColor: Color =
            if configuration.isPressed {
                Theme.surface
            } else if isHovered && isEnabled {
                Theme.surfaceRaised
            } else {
                Color.clear
            }
        let textColor = (isHovered && isEnabled) ? Theme.textPrimary : Theme.textSecondary

        configuration.label
            .font(Theme.fontCaption)
            .foregroundStyle(textColor)
            .padding(.horizontal, Theme.spacing12)
            .padding(.vertical, Theme.spacing8)
            .background(backgroundColor)
            .clipShape(shape)
            .overlay(shape.strokeBorder(Theme.border(for: contrast), lineWidth: Theme.hairlineWidth))
            .scaleEffect(configuration.isPressed && isEnabled && !reduceMotion ? Theme.buttonPressedScale : 1)
            .opacity(isEnabled ? (configuration.isPressed ? Theme.pressedOpacity : 1) : Theme.disabledOpacity)
            .animation(
                reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration),
                value: isHovered
            )
            .animation(
                reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration),
                value: configuration.isPressed
            )
            .onHover { hovering in
                isHovered = hovering
            }
    }
}
