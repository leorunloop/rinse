import SwiftUI

/// 菜单栏图标：单色模板 SF Symbol，有待处理扫描时切换为填充态。
package struct MenuBarLabel: View {
    private let hasPendingPlan: Bool

    package init(hasPendingPlan: Bool) {
        self.hasPendingPlan = hasPendingPlan
    }

    package var body: some View {
        Image(systemName: hasPendingPlan ? "drop.circle.fill" : "drop.circle")
            .symbolRenderingMode(.monochrome)
            .accessibilityLabel(hasPendingPlan ? "Rinse，有待处理扫描" : "Rinse")
    }
}
