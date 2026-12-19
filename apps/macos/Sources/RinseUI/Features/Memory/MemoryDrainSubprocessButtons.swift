import SwiftUI

/// 行内二次确认：警示胶囊，避免再弹系统 Alert。
struct SubprocessConfirmResetButton: View {
    let label: String
    let isDisabled: Bool
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    init(
        label: String = "确认重置",
        isDisabled: Bool,
        action: @escaping () -> Void
    ) {
        self.label = label
        self.isDisabled = isDisabled
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(Theme.fontMicro)
                .foregroundStyle(Theme.danger)
                .padding(.horizontal, Theme.spacing6)
                .padding(.vertical, Theme.spacing2)
                .background(Theme.danger.opacity(Theme.tintFillOpacity), in: Capsule())
                .overlay {
                    Capsule()
                        .strokeBorder(
                            Theme.danger.opacity(isHovered ? Theme.bannerBorderOpacity : 0),
                            lineWidth: Theme.hairlineWidth
                        )
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? Theme.disabledOpacity : 1)
        .onReliableHover { isHovered = $0 }
        .animation(
            reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration),
            value: isHovered
        )
        .accessibilityLabel(label)
    }
}

/// 行内取消胶囊：轻量暖石底，避免 macOS 给 plain 文字加下划线。
struct SubprocessCancelResetButton: View {
    let isDisabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(Theme.fontMicro)
                .foregroundStyle(Theme.textSecondary)
                .frame(width: Theme.spacing20, height: Theme.spacing20)
                .background(Theme.segmentedTrack, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? Theme.disabledOpacity : 1)
    }
}

/// 行内胶囊操作：常态浅暖石底，悬停切换为海盐青轻底，规避 plain 按钮的下划线。
struct SubprocessResetButton: View {
    let title: String
    let isDisabled: Bool
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Theme.fontCaption)
                .foregroundStyle(isHovered && !isDisabled ? Theme.accent : Theme.textSecondary)
                .padding(.horizontal, Theme.spacing8)
                .padding(.vertical, Theme.spacing4)
                .background(
                    isHovered && !isDisabled ? Theme.accentSubtle : Theme.segmentedTrack,
                    in: Capsule()
                )
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? Theme.disabledOpacity : 1)
        .onReliableHover { isHovered = $0 }
        .animation(
            reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration),
            value: isHovered
        )
    }
}

/// 组级批量操作：始终比单行暖石胶囊更亮一档，悬停再浮出一副海盐青细边。
struct SubprocessGroupResetButton: View {
    let title: String
    let isDisabled: Bool
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.accent)
                .padding(.horizontal, Theme.spacing8)
                .padding(.vertical, Theme.spacing4)
                .background(Theme.accentSubtle, in: Capsule())
                .overlay {
                    Capsule()
                        .strokeBorder(
                            Theme.accent.opacity(
                                isHovered ? Theme.bannerBorderOpacity : 0
                            ),
                            lineWidth: Theme.hairlineWidth
                        )
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? Theme.disabledOpacity : 1)
        .onReliableHover { isHovered = $0 }
        .animation(
            reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration),
            value: isHovered
        )
    }
}
