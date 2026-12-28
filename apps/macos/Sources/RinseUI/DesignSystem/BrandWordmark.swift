import SwiftUI

/// 全站统一的 `RINSE` 顶栏与菜单栏品牌字标；存在可用更新时在右上角点亮极简海盐青圆点并支持直达更新窗。
struct BrandWordmark: View {
    private static let badgeOffsetX: CGFloat = 6
    private static let badgeOffsetY: CGFloat = -2

    var font: Font = Theme.fontAction

    @Environment(AppUpdateModel.self) private var updater: AppUpdateModel?
    @State private var isHovered = false

    var body: some View {
        if let version = updater?.availableUpdateVersion {
            Button {
                updater?.presentSheet()
            } label: {
                wordmarkText
                    .overlay(alignment: .topTrailing) {
                        Circle()
                            .fill(Theme.accent)
                            .frame(width: Theme.spacing6, height: Theme.spacing6)
                            .offset(x: Self.badgeOffsetX, y: Self.badgeOffsetY)
                            .accessibilityHidden(true)
                    }
                    .padding(.horizontal, Theme.spacing6)
                    .padding(.vertical, Theme.spacing4)
                    .listRowBackground(isHovered: isHovered, cornerRadius: Theme.radiusChip)
                    .contentShape(RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous))
            }
            .buttonStyle(PressedOpacityButtonStyle())
            .padding(.horizontal, -Theme.spacing6)
            .onReliableHover { isHovered = $0 }
            .help("发现新版本 \(version)，点击查看更新")
            .accessibilityLabel("Rinse，发现新版本 \(version)，点击查看更新")
        } else {
            wordmarkText
        }
    }

    private var wordmarkText: some View {
        Text("RINSE")
            .font(font)
            .tracking(Theme.trackingWordmark)
            .foregroundStyle(Theme.textPrimary)
    }
}
