import SwiftUI

/// 统一元信息键值行：左弱标签 + 右侧单行数值，供检查器与详情卡片复用。
struct KeyValueRow: View {
    let label: String
    let value: String
    var valueColor: Color = Theme.textPrimary
    var valueFont: Font = Theme.fontCaption
    var truncationMode: Text.TruncationMode = .tail

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.spacing8) {
            Text(label)
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textTertiary(for: contrast))
            Spacer(minLength: Theme.spacing8)
            Text(value)
                .font(valueFont)
                .foregroundStyle(valueColor)
                .monospacedDigit()
                .lineLimit(1)
                .truncationMode(truncationMode)
        }
    }
}
