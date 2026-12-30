import SwiftUI

/// 面板底栏共享按钮：支持主操作（海盐青实底）与次级操作（暖白微边圆角矩形），可选圆点与计数。
struct PanelFooterButton: View {
    private static let buttonHeight: CGFloat = 34
    private static let cornerRadius: CGFloat = Theme.spacing8

    let icon: String
    let title: String
    var isPrimary = false
    var showsDot = false
    var count: Int? = nil
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
        let activeHover = isHovered && isEnabled

        Button(action: action) {
            HStack(spacing: Theme.spacing4) {
                Image(systemName: icon)
                    .font(Theme.fontCaption)
                    .foregroundStyle(
                        isPrimary
                            ? Theme.onAccent
                            : (activeHover ? Theme.textPrimary : Theme.textSecondary)
                    )
                    .accessibilityHidden(true)
                Text(title)
                    .font(Theme.fontCaption)
                    .fontWeight(isPrimary ? .medium : .regular)
                    .foregroundStyle(isPrimary ? Theme.onAccent : Theme.textPrimary)
                    .lineLimit(1)
                if showsDot {
                    StatusDot(color: Theme.accent, diameter: 6)
                        .accessibilityHidden(true)
                }
                if let count {
                    Text("\(count)")
                        .font(Theme.fontCaption)
                        .foregroundStyle(Theme.textTertiary(for: contrast))
                        .monospacedDigit()
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: Self.buttonHeight)
            .background(
                isPrimary
                    ? (activeHover ? Theme.accent.opacity(Theme.buttonHoverOpacity) : Theme.accent)
                    : (activeHover ? Theme.surfaceRaised : Theme.surfaceSubtle),
                in: shape
            )
            .overlay {
                if !isPrimary {
                    shape.strokeBorder(
                        Theme.cardBorder(for: contrast, isHovered: activeHover),
                        lineWidth: Theme.hairlineWidth
                    )
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(PressedOpacityButtonStyle())
        .opacity(isEnabled ? 1 : Theme.disabledOpacity)
        .onReliableHover { isHovered = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration), value: activeHover)
    }
}
