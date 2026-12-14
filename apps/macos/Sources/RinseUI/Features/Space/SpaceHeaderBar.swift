import SwiftUI

/// 空间页 52pt 统一顶栏：品牌、四段导航与扫描状态。
struct SpaceHeaderBar: View {
    let space: SpaceViewModel
    let isFullScreen: Bool
    let isScanning: Bool
    let isSpaceScanning: Bool
    let onNavigate: (AppRoute) -> Void

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        HStack(alignment: .center, spacing: Theme.spacing12) {
            Text("RINSE")
                .font(Theme.fontAction)
                .tracking(Theme.trackingWordmark)
                .foregroundStyle(Theme.textPrimary)

            if space.phase == .browsing {
                Text("空间")
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
            }

            Spacer(minLength: Theme.spacing16)

            statusLabel
        }
        .pageHeaderChrome(isFullScreen: isFullScreen)
        .overlay(alignment: .center) {
            TopNavPill(
                selection: .space,
                isScanning: isScanning,
                isSpaceScanning: isSpaceScanning,
                onSelect: onNavigate
            )
        }
    }

    @ViewBuilder private var statusLabel: some View {
        if space.isApplying {
            Text("正在移入废纸篓")
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.accent)
        } else if space.phase == .scanning {
            Text("扫描中")
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.accent)
        }
    }
}
