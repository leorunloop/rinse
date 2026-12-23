import SwiftUI

/// 统一页面底部发丝线安全铭牌：左侧安全边界说明 + 右侧可选版本标识。
struct SafetyFooter: View {
    let leadingCaption: String
    var showsVersion = true
    var topPadding: CGFloat = 0

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spacing12) {
            Hairline(color: Theme.borderSubtle)
            HStack(alignment: .firstTextBaseline, spacing: Theme.spacing12) {
                Text(leadingCaption)
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: Theme.spacing8)
                if showsVersion {
                    Text(AppVersion.footerCaption)
                        .font(Theme.fontMicro)
                        .foregroundStyle(Theme.textTertiary(for: contrast))
                        .monospacedDigit()
                        .lineLimit(1)
                }
            }
        }
        .padding(.top, topPadding)
        .accessibilityElement(children: .combine)
    }
}
