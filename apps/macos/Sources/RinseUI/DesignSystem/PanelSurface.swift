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

    /// 悬浮白瓷浮层外观：纯白底 + 仅作用于底板的双层漫射落影 + 微边（避免阴影投射到内部子控件）。
    func porcelainPopoverSurface() -> some View {
        modifier(PorcelainPopoverSurface())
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

private struct PorcelainPopoverSurface: ViewModifier {
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous)
        content
            .background {
                shape
                    .fill(Theme.surface)
                    .shadow(color: Theme.popoverAmbientShadow, radius: 4, x: 0, y: 1)
                    .shadow(color: Theme.popoverElevatedShadow, radius: 24, x: 0, y: 10)
            }
            .overlay {
                shape.strokeBorder(
                    Theme.cardBorder(for: contrast, isHovered: true),
                    lineWidth: Theme.hairlineWidth
                )
            }
    }
}
