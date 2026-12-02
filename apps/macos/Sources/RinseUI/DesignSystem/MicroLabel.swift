import SwiftUI

/// 小标签：卡片或分段里的栏目名。
struct MicroLabel: View {
    @Environment(\.colorSchemeContrast) private var contrast

    let text: String

    var body: some View {
        Text(text)
            .font(Theme.fontCaption)
            .foregroundStyle(Theme.textTertiary(for: contrast))
            .tracking(Theme.trackingLabel)
    }
}
