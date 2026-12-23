import SwiftUI

/// 左侧导览卡统一底部统计页脚：顶部分割发丝线 + 左标签 + 右等宽计数。
struct RailFooter: View {
    let title: String
    let countText: String

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(spacing: 0) {
            Hairline(color: Theme.borderSubtle)
            HStack(spacing: Theme.spacing8) {
                Text(title)
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                    .lineLimit(1)
                Spacer(minLength: Theme.spacing4)
                Text(countText)
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                    .monospacedDigit()
            }
            .padding(.horizontal, Theme.spacing20)
            .padding(.vertical, Theme.spacing12)
        }
    }
}
