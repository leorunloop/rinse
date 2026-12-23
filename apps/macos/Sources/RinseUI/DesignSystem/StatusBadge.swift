import SwiftUI

/// 统一语义微徽标：用于状态标签、来源标识、占用占比与风险提示。
struct StatusBadge: View {
    let title: String
    let foreground: Color
    let background: Color
    var horizontalPadding: CGFloat = Theme.spacing6

    var body: some View {
        Text(title)
            .font(Theme.fontMicro)
            .foregroundStyle(foreground)
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, Theme.spacing2)
            .background(background, in: Capsule())
            .fixedSize()
    }
}
