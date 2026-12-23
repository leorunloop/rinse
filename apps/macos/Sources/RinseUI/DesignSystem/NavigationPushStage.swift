import SwiftUI

/// 原生 macOS 桌面器物风格的 Z 轴微景深导航舞台（契合「A 纸」稳重画布与固定顶栏）：
/// - Push：一级页在底层轻微后退（`0.988` + 淡出，zIndex 0），二级页从极近处落定（`1.012 → 1.0` + 淡入，zIndex 1）；
/// - Back：二级页轻收退场（`1.0 → 0.988` + 淡出），一级页从后景平滑浮回（`0.988 → 1.0`）；
/// - 零 `@State` 方向延迟，支持中途打断，并在「减弱动态效果」开启时自动退化为无缩放淡入。
struct NavigationPushStage<Root: View, Detail: View>: View {
    let isPushed: Bool
    @ViewBuilder let root: () -> Root
    @ViewBuilder let detail: () -> Detail

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if isPushed {
                detail()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.background)
                    .zIndex(1)
                    .transition(detailTransition)
            } else {
                root()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.background)
                    .zIndex(0)
                    .transition(rootTransition)
            }
        }
        .clipped()
        .animation(Theme.pagePushAnimation(reduceMotion: reduceMotion), value: isPushed)
    }

    private var rootTransition: AnyTransition {
        if reduceMotion {
            return .opacity
        }
        return .modifier(
            active: NavigationDepthModifier(scale: 0.988, opacity: 0),
            identity: NavigationDepthModifier(scale: 1.0, opacity: 1)
        )
    }

    private var detailTransition: AnyTransition {
        if reduceMotion {
            return .opacity
        }
        return .asymmetric(
            insertion: .modifier(
                active: NavigationDepthModifier(scale: 1.012, opacity: 0),
                identity: NavigationDepthModifier(scale: 1.0, opacity: 1)
            ),
            removal: .modifier(
                active: NavigationDepthModifier(scale: 0.988, opacity: 0),
                identity: NavigationDepthModifier(scale: 1.0, opacity: 1)
            )
        )
    }
}

private struct NavigationDepthModifier: ViewModifier {
    let scale: CGFloat
    let opacity: Double

    func body(content: Content) -> some View {
        content
            .scaleEffect(scale)
            .opacity(opacity)
    }
}
