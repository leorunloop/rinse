import SwiftUI

/// 主行动按钮：一屏最多一个，固定胶囊、32pt 高，海盐青渐变 + 轻投影。
struct PrimaryButtonStyle: ButtonStyle {
    var tint: Color = Theme.accent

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
                tint.opacity(fillOpacity * Theme.buttonGradientTopOpacity),
                tint.opacity(fillOpacity),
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
                color: isEnabled ? tint.opacity(Theme.accentGlowOpacity) : .clear,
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
            .onDisappear { isHovered = false }
    }
}

/// 顶栏左上角一体化返回按钮：`<` 与页面标题合为一个连续无背景热区。
/// 常态、悬停、按压全状态零背景色；悬停仅做静态强调色切换（零位移、零闪烁），按压降低透明度。
struct ChromeBackButton: View {
    let title: String
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: Theme.spacing4) {
                Image(systemName: "chevron.left")
                    .font(Theme.fontBackChevron)
                    .foregroundStyle(isHovered && isEnabled ? Theme.accent : Theme.textSecondary)

                Text(title)
                    .font(Theme.fontAction)
                    .foregroundStyle(Theme.textPrimary)
                    .accessibilityAddTraits(.isHeader)
            }
            .frame(minHeight: Theme.spacing28)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressedOpacityButtonStyle())
        .keyboardShortcut(.cancelAction)
        .opacity(isEnabled ? 1 : Theme.disabledOpacity)
        .transaction { transaction in
            transaction.animation = nil
        }
        .onReliableHover { hovering in
            if isHovered != hovering {
                isHovered = hovering
            }
        }
        .onDisappear { isHovered = false }
    }
}

/// 统一轻量按压样式：按压时降低不透明度，可选轻缩放物理回弹；供所有自定义外观的按钮复用。
struct PressedOpacityButtonStyle: ButtonStyle {
    var scalesOnPress = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(
                scalesOnPress && configuration.isPressed && !reduceMotion
                    ? Theme.buttonPressedScale
                    : 1
            )
            .opacity(configuration.isPressed ? Theme.pressedOpacity : 1)
            .animation(
                scalesOnPress && !reduceMotion
                    ? .easeOut(duration: Theme.transitionDuration)
                    : nil,
                value: configuration.isPressed
            )
    }
}

/// 强调色轻量文字链接按钮：常态纯强调色文字，悬停浮出浅青圆角底，按压降透明。
struct AccentLinkButtonStyle: ButtonStyle {
    var font: Font = Theme.fontMicro

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(font)
            .foregroundStyle(Theme.accent)
            .padding(.horizontal, Theme.spacing6)
            .padding(.vertical, Theme.spacing2)
            .background(
                isHovered && isEnabled ? Theme.accentSubtle : Color.clear,
                in: RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous)
            )
            .contentShape(Rectangle())
            .opacity(isEnabled ? (configuration.isPressed ? Theme.pressedOpacity : 1) : Theme.disabledOpacity)
            .onReliableHover { isHovered = $0 }
            .animation(reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration), value: isHovered)
    }
}

/// 浅底强调胶囊按钮：常态浅青胶囊，悬停或高对比度时浮出强调细边，按压降透明。
struct TintedPillButtonStyle: ButtonStyle {
    var tint: Color = Theme.accent
    var background: Color = Theme.accentSubtle
    var font: Font = Theme.fontMicro

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(font)
            .foregroundStyle(tint)
            .padding(.horizontal, Theme.spacing8)
            .padding(.vertical, Theme.spacing4)
            .background(background, in: Capsule())
            .overlay {
                Capsule()
                    .strokeBorder(
                        tint.opacity(
                            (isHovered && isEnabled) || contrast == .increased
                                ? Theme.tintBorderOpacity
                                : 0
                        ),
                        lineWidth: Theme.hairlineWidth
                    )
            }
            .contentShape(Capsule())
            .opacity(isEnabled ? (configuration.isPressed ? Theme.pressedOpacity : 1) : Theme.disabledOpacity)
            .onReliableHover { isHovered = $0 }
            .animation(reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration), value: isHovered)
    }
}

/// 顶栏右上角无边框轻量文字按钮：常态透明，悬停出现极浅暖灰底。
struct ChromeGhostToolbarButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.fontCaption)
            .foregroundStyle(isHovered && isEnabled ? Theme.textPrimary : Theme.textSecondary)
            .padding(.horizontal, Theme.spacing8)
            .frame(minHeight: Theme.spacing28)
            .background(
                isHovered && isEnabled ? Theme.segmentedTrack : Color.clear,
                in: RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous)
            )
            .opacity(isEnabled ? (configuration.isPressed ? Theme.pressedOpacity : 1) : Theme.disabledOpacity)
            .contentShape(RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous))
            .onReliableHover { isHovered = $0 }
            .onDisappear { isHovered = false }
    }
}

/// 顶栏右上角无边框轻量图标按钮：常态透明，悬停出现圆形浅暖灰底。
struct ChromeGhostIconButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isHovered && isEnabled ? Theme.textPrimary : Theme.textSecondary)
            .frame(width: Theme.spacing28, height: Theme.spacing28)
            .background(isHovered && isEnabled ? Theme.segmentedTrack : Color.clear, in: Circle())
            .opacity(isEnabled ? (configuration.isPressed ? Theme.pressedOpacity : 1) : Theme.disabledOpacity)
            .contentShape(Circle())
            .onReliableHover { isHovered = $0 }
            .onDisappear { isHovered = false }
    }
}
