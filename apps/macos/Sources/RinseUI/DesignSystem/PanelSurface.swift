import SwiftUI

/// 卡片：带内边距的「面」。
struct PanelSurface<Content: View>: View {
    private let isRaised: Bool
    private let content: Content

    /// 创建一张卡片。
    ///
    /// - Parameters:
    ///   - isRaised: 用高一级的背景色阶，给需要从同级卡片里突出的内容。
    ///   - content: 卡片里的内容。
    init(isRaised: Bool = false, @ViewBuilder content: () -> Content) {
        self.isRaised = isRaised
        self.content = content()
    }

    var body: some View {
        content
            .padding(Theme.spacing16)
            .surfaceChrome(background: isRaised ? Theme.surfaceRaised : Theme.surface)
    }
}

extension View {
    /// 套上「面」的外观：背景色阶 + 圆角 + 描边。层级靠背景色阶，不用阴影。
    func surfaceChrome(background: Color = Theme.surface) -> some View {
        modifier(SurfaceChrome(background: background))
    }
}

private struct SurfaceChrome: ViewModifier {
    let background: Color
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.radiusSurface, style: .continuous)
        content
            .background(background)
            .clipShape(shape)
            .overlay(shape.strokeBorder(Theme.border(for: contrast), lineWidth: Theme.hairlineWidth))
    }
}
