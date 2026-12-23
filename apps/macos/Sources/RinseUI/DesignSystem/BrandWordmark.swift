import SwiftUI

/// 全站统一的 `RINSE` 顶栏与菜单栏品牌字标。
struct BrandWordmark: View {
    var font: Font = Theme.fontAction

    var body: some View {
        Text("RINSE")
            .font(font)
            .tracking(Theme.trackingWordmark)
            .foregroundStyle(Theme.textPrimary)
    }
}
