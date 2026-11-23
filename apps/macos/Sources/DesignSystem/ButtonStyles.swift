import SwiftUI

/// 主操作按钮：实心强调色。一屏只有一个。
struct PrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Theme.background)
            .padding(.horizontal, Theme.spacing16)
            .padding(.vertical, Theme.spacing8)
            .background(Theme.accent.opacity(configuration.isPressed ? 0.75 : 1))
            .clipShape(RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous))
    }
}

/// 次要操作按钮：只有描边，按下时才填充。
struct GhostButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous)
        configuration.label
            .font(Theme.fontCaption)
            .foregroundStyle(Theme.textSecondary)
            .padding(.horizontal, Theme.spacing12)
            .padding(.vertical, Theme.spacing8)
            .background(Theme.surface.opacity(configuration.isPressed ? 1 : 0))
            .clipShape(shape)
            .overlay(shape.strokeBorder(Theme.border, lineWidth: Theme.hairlineWidth))
    }
}
