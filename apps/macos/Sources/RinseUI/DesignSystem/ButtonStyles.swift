import SwiftUI

/// 主行动按钮：一屏最多一个，固定胶囊、32pt 高，海盐青渐变 + 轻投影。
struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        let isPressed = configuration.isPressed && isEnabled
        let fillOpacity: Double =
            if isPressed {
                Theme.pressedOpacity
            } else if isHovered && isEnabled {
                Theme.buttonHoverOpacity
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
        let shadowRadius: CGFloat =
            if isPressed {
                Theme.accentGlowPressedRadius
            } else if isHovered && isEnabled {
                Theme.accentGlowHoverRadius
            } else {
                Theme.accentGlowRadius
            }
        let shadowY: CGFloat =
            if isPressed {
                Theme.accentGlowPressedY
            } else if isHovered && isEnabled {
                Theme.accentGlowHoverY
            } else {
                Theme.accentGlowY
            }

        configuration.label
            .font(Theme.fontAction)
            .foregroundStyle(Theme.onAccent)
            .padding(.horizontal, Theme.spacing16)
            .frame(
                minWidth: Theme.buttonMinWidth,
                minHeight: Theme.buttonHeight,
                maxHeight: Theme.buttonHeight
            )
            .background(buttonFill)
            .overlay(alignment: .top) {
                Rectangle()
                    .fill(Theme.topInnerHighlight)
                    .frame(height: Theme.hairlineWidth)
            }
            .clipShape(Capsule())
            .contentShape(Capsule())
            .overlay {
                if contrast == .increased {
                    Capsule().strokeBorder(Theme.borderHighContrast, lineWidth: Theme.hairlineWidth)
                }
            }
            .shadow(
                color: isEnabled ? Theme.accent.opacity(Theme.accentGlowOpacity) : .clear,
                radius: shadowRadius,
                x: 0,
                y: shadowY
            )
            .scaleEffect(isPressed && !reduceMotion ? Theme.buttonPressedScale : 1)
            .opacity(isEnabled ? 1 : Theme.disabledOpacity)
            .animation(reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration), value: isHovered)
            .animation(
                reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration),
                value: configuration.isPressed
            )
            .onReliableHover { hovering in isHovered = hovering }
    }
}

/// 次行动按钮：白底胶囊、32pt 高，与主按钮同高，靠描边与中性短落影浮起。
struct SecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        let isActive = isHovered && isEnabled
        let shadowColor: Color =
            if configuration.isPressed {
                .clear
            } else if isActive {
                Theme.cardShadowHover
            } else {
                Theme.cardShadow
            }
        let shadowRadius = isActive ? Theme.secondaryShadowHoverRadius : Theme.secondaryShadowRadius
        let shadowY = isActive ? Theme.secondaryShadowHoverY : Theme.secondaryShadowY

        configuration.label
            .font(Theme.fontCaption)
            .foregroundStyle(isActive ? Theme.textPrimary : Theme.textSecondary)
            .padding(.horizontal, Theme.spacing16)
            .frame(
                minWidth: Theme.buttonMinWidth,
                minHeight: Theme.buttonHeight,
                maxHeight: Theme.buttonHeight
            )
            .background(Theme.surface, in: Capsule())
            .overlay {
                Capsule().strokeBorder(
                    Theme.cardBorder(for: contrast, isHovered: isActive),
                    lineWidth: Theme.hairlineWidth
                )
            }
            .contentShape(Capsule())
            .shadow(color: isEnabled ? shadowColor : .clear, radius: shadowRadius, x: 0, y: shadowY)
            .scaleEffect(configuration.isPressed && isEnabled && !reduceMotion ? Theme.buttonPressedScale : 1)
            .opacity(isEnabled ? (configuration.isPressed ? Theme.pressedOpacity : 1) : Theme.disabledOpacity)
            .animation(reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration), value: isHovered)
            .animation(
                reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration),
                value: configuration.isPressed
            )
            .onReliableHover { hovering in isHovered = hovering }
    }
}

/// 三级弱操作：纯文字、无底色、无描边、无阴影，与主次按钮保持同一 32pt 中线。
struct TextButtonStyle: ButtonStyle {
    /// 可选的强调色；用于压力偏高时的轻量提醒。
    var tint: Color?

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.fontCaption)
            .foregroundStyle(
                tint
                    ?? ((isHovered && isEnabled) || contrast == .increased
                        ? Theme.textPrimary
                        : Theme.textSecondary)
            )
            .padding(.horizontal, Theme.spacing8)
            .frame(minHeight: Theme.buttonHeight, maxHeight: Theme.buttonHeight)
            .contentShape(Capsule())
            .opacity(isEnabled ? (configuration.isPressed ? Theme.pressedOpacity : 1) : Theme.disabledOpacity)
            .animation(reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration), value: isHovered)
            .animation(
                reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration),
                value: configuration.isPressed
            )
            .onReliableHover { hovering in isHovered = hovering }
    }
}

/// 纯图标按钮：固定 28×28 热区、6pt 圆角矩形底，不投影。
struct IconButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.fontBody)
            .foregroundStyle(
                (isHovered && isEnabled) || contrast == .increased
                    ? Theme.textPrimary
                    : Theme.textSecondary
            )
            .frame(width: Theme.spacing28, height: Theme.spacing28)
            .background(
                isHovered && isEnabled ? Theme.surfaceRaised : Color.clear,
                in: RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous))
            .opacity(isEnabled ? (configuration.isPressed ? Theme.pressedOpacity : 1) : Theme.disabledOpacity)
            .animation(reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration), value: isHovered)
            .animation(
                reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration),
                value: configuration.isPressed
            )
            .onReliableHover { hovering in isHovered = hovering }
    }
}
