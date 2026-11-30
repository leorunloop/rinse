import SwiftUI

/// 小标签：卡片里的栏目名。
struct MicroLabel: View {
    let text: String

    var body: some View {
        Text(text)
            .font(Theme.fontCaption)
            .foregroundStyle(Theme.textTertiary)
            .tracking(Theme.trackingLabel)
    }
}
