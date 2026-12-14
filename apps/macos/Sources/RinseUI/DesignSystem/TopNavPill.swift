import SwiftUI

/// 52pt 统一顶栏中的四段胶囊导航：概览 / 清理 / 卸载 / 空间。
struct TopNavPill: View {
    let selection: AppRoute
    let isScanning: Bool
    var isSpaceScanning = false
    let onSelect: (AppRoute) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isPulsing = false

    private static let items: [(route: AppRoute, title: String)] = [
        (.overview, "概览"),
        (.scan, "清理"),
        (.uninstall, "卸载"),
        (.space, "空间"),
    ]
    private static let itemWidth: CGFloat = 48
    private static let dotSize: CGFloat = 6
    private static let dotOffset: CGFloat = 3

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(Self.items.enumerated()), id: \.offset) { _, item in
                navButton(route: item.route, title: item.title)
            }
        }
        .padding(Theme.segmentedPadding)
        .background(Capsule().fill(Theme.segmentedTrack))
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: Theme.pulseDuration).repeatForever(autoreverses: true)) {
                isPulsing = true
            }
        }
    }

    private func navButton(route: AppRoute, title: String) -> some View {
        Button {
            onSelect(route)
        } label: {
            Text(title)
                .font(Theme.fontCaption)
                .foregroundStyle(selection == route ? Theme.textPrimary : Theme.textSecondary)
                .padding(.vertical, Theme.spacing6)
                .frame(width: Self.itemWidth)
                .background {
                    if selection == route {
                        Capsule()
                            .fill(Theme.surface)
                            .shadow(
                                color: Theme.cardShadow,
                                radius: Theme.segmentedShadowRadius,
                                x: 0,
                                y: Theme.segmentedShadowY
                            )
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selection == route ? [.isSelected] : [])
        .overlay(alignment: .topTrailing) {
            if route == .scan, isScanning, selection != .scan {
                scanDot(label: "后台扫描进行中")
            } else if route == .space, isSpaceScanning, selection != .space {
                scanDot(label: "空间扫描进行中")
            }
        }
    }

    private func scanDot(label: String) -> some View {
        Circle()
            .fill(Theme.accent)
            .frame(width: Self.dotSize, height: Self.dotSize)
            .offset(x: Self.dotOffset, y: -Self.dotOffset)
            .opacity(isPulsing ? 0.45 : 1)
            .accessibilityLabel(label)
    }
}
