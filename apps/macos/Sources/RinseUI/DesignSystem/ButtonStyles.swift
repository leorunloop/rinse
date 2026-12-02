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
