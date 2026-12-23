import AppKit
import SwiftUI

/// 52pt 统一顶栏中的五段胶囊导航：概览 / 清理 / 卸载 / 空间 / 顾问。
/// 底层采用原生 AppKit `CALayer` + `CASpringAnimation` 驱动滑块，通过 WindowServer GPU 独立渲染。
struct TopNavPill: View {
    let selection: AppRoute
    let isScanning: Bool
    var isSpaceScanning = false
    /// 控制全局胶囊显隐：底层实例永久常驻，仅通过 `CALayer` 原生透明度淡入淡出，避免重建与跳动。
    var isVisible = true
    let onSelect: (AppRoute) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        TopNavPillRepresentable(
            selection: selection,
            isScanning: isScanning,
            isSpaceScanning: isSpaceScanning,
            isVisible: isVisible,
            reduceMotion: reduceMotion,
            contrast: contrast,
            colorScheme: colorScheme,
            onSelect: onSelect
        )
        .frame(width: TopNavPillMetrics.totalWidth, height: TopNavPillMetrics.totalHeight)
        .allowsHitTesting(isVisible)
        .accessibilityHidden(!isVisible)
    }
}

enum TopNavPillMetrics {
    static let items: [(route: AppRoute, title: String)] = [
        (.overview, "概览"), (.scan, "清理"), (.uninstall, "卸载"), (.space, "空间"), (.advisor, "顾问"),
    ]
    static let itemWidth: CGFloat = 56
    static let itemHeight: CGFloat = 28
    static let itemSpacing: CGFloat = Theme.spacing4
    static let trackPadding: CGFloat = Theme.segmentedPadding
    static let dotSize: CGFloat = 5
    static let dotInset: CGFloat = 6
    static let labelFontSize: CGFloat = 12
    static let springStiffness: CGFloat = 360
    static let springDamping: CGFloat = 32
    static let hoverFadeDuration: CFTimeInterval = 0.12
    static let visibilityFadeDuration: CFTimeInterval = 0.14
    static let visibilityHideDuration: CFTimeInterval = 0.09

    static var totalWidth: CGFloat {
        let count = CGFloat(items.count)
        return trackPadding * 2 + itemWidth * count + itemSpacing * (count - 1)
    }

    static var totalHeight: CGFloat { trackPadding * 2 + itemHeight }

    static func index(for route: AppRoute) -> Int {
        items.firstIndex { $0.route == route } ?? 0
    }

    static func slotRect(at index: Int) -> CGRect {
        let x = trackPadding + CGFloat(index) * (itemWidth + itemSpacing)
        return CGRect(x: x, y: trackPadding, width: itemWidth, height: itemHeight)
    }
}

struct TopNavPillRepresentable: NSViewRepresentable {
    let selection: AppRoute
    let isScanning: Bool
    let isSpaceScanning: Bool
    let isVisible: Bool
    let reduceMotion: Bool
    let contrast: ColorSchemeContrast
    let colorScheme: ColorScheme
    let onSelect: (AppRoute) -> Void

    func makeNSView(context: Context) -> TopNavPillNSView {
        let view = TopNavPillNSView()
        view.configure(from: self, animated: false)
        return view
    }

    func updateNSView(_ nsView: TopNavPillNSView, context: Context) {
        nsView.configure(from: self, animated: true)
    }
}
