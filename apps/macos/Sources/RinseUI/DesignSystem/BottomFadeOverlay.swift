import SwiftUI

extension View {
    /// 在滚动容器底部叠加与卡片底色衔接的渐隐遮罩，提示下方仍有内容且不拦截点击。
    func bottomFadeOverlay(
        color: Color = Theme.surface,
        height: CGFloat = Theme.spacing20
    ) -> some View {
        overlay(alignment: .bottom) {
            LinearGradient(
                colors: [color.opacity(0), color],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: height)
            .allowsHitTesting(false)
        }
    }
}
