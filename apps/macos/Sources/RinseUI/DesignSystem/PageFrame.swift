import SwiftUI

extension View {
    /// 为主页面内容区施加统一外边距（顶部 `Theme.pageTopPadding`，其余三边 `Theme.pagePadding`）
    /// 与居中可读宽度约束。
    ///
    /// 当外层包有垂直 `ScrollView` 时传入容器可用高度，以确保内容未溢出时依然严格贴合上下等距外边距。
    func pageContentFrame(scrollableMinHeight: CGFloat? = nil) -> some View {
        modifier(PageContentFrameModifier(scrollableMinHeight: scrollableMinHeight))
    }

    /// 为 52pt 统一顶栏施加与页面内容对齐的安全外边距（非全屏避让交通灯，右侧与全屏左侧对齐 `Theme.pagePadding`）。
    func pageHeaderChrome(isFullScreen: Bool) -> some View {
        padding(.leading, isFullScreen ? Theme.pagePadding : Theme.trafficLightInset)
            .padding(.trailing, Theme.pagePadding)
            .frame(height: Theme.chromeBarHeight)
            .background(Theme.headerSurface)
            .zIndex(1)
    }
}

private struct PageContentFrameModifier: ViewModifier {
    let scrollableMinHeight: CGFloat?

    func body(content: Content) -> some View {
        let innerMinHeight = scrollableMinHeight.map {
            max(0, $0 - Theme.pageTopPadding - Theme.pagePadding)
        }

        Group {
            if let innerMinHeight {
                content
                    .frame(maxWidth: .infinity, minHeight: innerMinHeight, alignment: .topLeading)
            } else {
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .padding(.top, Theme.pageTopPadding)
        .padding(.horizontal, Theme.pagePadding)
        .padding(.bottom, Theme.pagePadding)
        .frame(maxWidth: Theme.pageMaxWidth)
        .frame(maxWidth: .infinity, alignment: .top)
    }
}
