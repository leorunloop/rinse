import SwiftUI

extension View {
    /// 统一的列表行选中与悬停圆角底色，消除各列表行重复的 `RoundedRectangle.fill(...)` 样板。
    func listRowBackground(
        isSelected: Bool = false,
        isHovered: Bool,
        cornerRadius: CGFloat = Theme.radiusChip
    ) -> some View {
        background(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(
                    isSelected
                        ? Theme.railSelectedFill
                        : (isHovered ? Theme.surfaceSubtle : Color.clear)
                )
        )
    }
}

/// 分组入口列表浮卡：纯白陶瓷浮卡 + 顶部弱分组标题 + 无行间分割线的紧凑列表。
struct GroupedListCard<Content: View>: View {
    let title: String
    var rowSpacing: CGFloat = Theme.spacing4
    @ViewBuilder let content: () -> Content

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        BentoCard(padding: Theme.spacing8, isInteractive: false) {
            VStack(alignment: .leading, spacing: Theme.spacing12) {
                Text(title)
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                    .padding(.horizontal, Theme.spacing8)
                    .padding(.top, Theme.spacing8)
                VStack(spacing: rowSpacing) {
                    content()
                }
            }
            .padding(.bottom, Theme.spacing4)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
