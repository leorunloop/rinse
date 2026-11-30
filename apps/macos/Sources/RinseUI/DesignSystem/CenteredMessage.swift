import SwiftUI

/// 占满可用空间、居中显示的一段说明：空态、加载中、出错时用。
struct CenteredMessage<Icon: View, Accessory: View>: View {
    private let title: String
    private let detail: String
    private let icon: Icon
    private let accessory: Accessory

    /// 创建一段说明。
    ///
    /// - Parameters:
    ///   - title: 一句话说明当前状态。
    ///   - detail: 补充说明：为什么是这样、接下来可以做什么。
    ///   - icon: 标题上方的图标或进度指示。
    ///   - accessory: 说明下方的操作（例如「重试」按钮）。
    init(
        title: String,
        detail: String,
        @ViewBuilder icon: () -> Icon,
        @ViewBuilder accessory: () -> Accessory = { EmptyView() }
    ) {
        self.title = title
        self.detail = detail
        self.icon = icon()
        self.accessory = accessory()
    }

    var body: some View {
        VStack(spacing: Theme.spacing8) {
            icon
            Text(title)
                .font(Theme.fontBody)
                .foregroundStyle(Theme.textPrimary)
            Text(detail)
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textTertiary)
                .multilineTextAlignment(.center)
            accessory
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
