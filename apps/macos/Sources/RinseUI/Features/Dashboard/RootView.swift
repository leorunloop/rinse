import SwiftUI

/// 主窗口：顶栏、指标区、控制条、结果区自上而下排开。
package struct RootView: View {
    /// 右侧读数面板的宽度。
    private static let readoutsWidth: CGFloat = 320
    /// 窗口的最小尺寸：再小，结果表就排不下各列了。
    private static let minimumSize = CGSize(width: 960, height: 680)

    private let model: AppModel

    package init(model: AppModel) {
        self.model = model
    }

    package var body: some View {
        VStack(alignment: .leading, spacing: Theme.spacing24) {
            HeaderBar(model: model)
            HStack(alignment: .top, spacing: Theme.spacing16) {
                ReclaimableCard(plan: model.lastScan?.plan)
                    .frame(maxWidth: .infinity, alignment: .leading)
                ReadoutsPanel(model: model)
                    .frame(width: Self.readoutsWidth)
            }
            ControlBar(model: model)
            ResultsPanel(model: model)
        }
        .padding(Theme.spacing32)
        .frame(minWidth: Self.minimumSize.width, minHeight: Self.minimumSize.height)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.background)
        .preferredColorScheme(.dark)
        .modifier(LiveUpdateLifecycle(model: model))
    }
}
