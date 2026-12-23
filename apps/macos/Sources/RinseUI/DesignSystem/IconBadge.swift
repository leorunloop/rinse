import SwiftUI

/// 统一语义图标底块徽章：用于入口行、弹窗头、卡片图标与状态标识。
struct IconBadge: View {
    enum Shape {
        case circle
        case roundedRect(CGFloat = Theme.radiusChip)
    }

    let systemName: String
    var font: Font = Theme.fontCardIcon
    var foreground: Color = Theme.accent
    var background: Color = Theme.accentSubtle
    var size: CGFloat = Theme.spacing24
    var shape: Shape = .circle

    var body: some View {
        ZStack {
            switch shape {
            case .circle:
                Circle().fill(background)
            case .roundedRect(let radius):
                RoundedRectangle(cornerRadius: radius, style: .continuous).fill(background)
            }
            Image(systemName: systemName)
                .font(font)
                .foregroundStyle(foreground)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
