import SwiftUI

/// 底部悬浮轻提示的语义色调。
enum FloatingToastTone: Equatable {
    case success
    case neutral
    case danger

    var iconName: String {
        switch self {
        case .success: "checkmark.circle"
        case .neutral: "info.circle"
        case .danger: "exclamationmark.triangle"
        }
    }

    var iconColor: Color {
        switch self {
        case .success: Theme.accent
        case .neutral: Theme.textSecondary
        case .danger: Theme.danger
        }
    }

    var surfaceColor: Color {
        switch self {
        case .success: Theme.toastSuccessSurface
        case .neutral: Theme.toastNeutralSurface
        case .danger: Theme.toastDangerSurface
        }
    }

    func borderColor(for contrast: ColorSchemeContrast) -> Color {
        if contrast == .increased {
            return Theme.borderHighContrast
        }
        switch self {
        case .success: return Theme.toastSuccessBorder
        case .neutral: return Theme.toastNeutralBorder
        case .danger: return Theme.toastDangerBorder
        }
    }
}

/// 底部悬浮轻提示的数据载体。
struct FloatingToastItem: Equatable {
    let id: String
    let tone: FloatingToastTone
    let message: String
    /// 可选右侧轻量动作按钮文案（如「查看更新」）。
    let actionLabel: String?
    /// 自动消失时长（秒）；`nil` 表示常驻直到用户手动关闭。
    let autoDismissSeconds: Double?

    init(
        id: String,
        tone: FloatingToastTone,
        message: String,
        actionLabel: String? = nil,
        autoDismissSeconds: Double? = nil
    ) {
        self.id = id
        self.tone = tone
        self.message = message
        self.actionLabel = actionLabel
        self.autoDismissSeconds = autoDismissSeconds
    }
}

/// 悬浮轻提示的停靠位置。
enum FloatingToastPlacement: Equatable {
    /// 居中停靠在 52pt 顶栏正中（二级页默认，与一级页 `TopNavPill` 同位，对内容零遮挡）。
    case topChrome
    /// 居中悬浮在 52pt 顶栏正下方（用于顶栏中央已被分段栏占用、底部又有操作栏的页面）。
    case belowChrome
    /// 居中悬浮在页面底部（用于顶栏中央已被导航胶囊占用的页面）。
    case bottom
}

extension View {
    /// 叠加悬浮轻提示；采用 `.overlay` 浮层，绝不挤压或顶动页面卡片布局。
    func floatingToast(
        _ item: FloatingToastItem?,
        placement: FloatingToastPlacement = .topChrome,
        bottomPadding: CGFloat = Theme.pagePadding,
        onAction: (() -> Void)? = nil,
        onDismiss: @escaping () -> Void
    ) -> some View {
        modifier(
            FloatingToastOverlayModifier(
                item: item,
                placement: placement,
                bottomPadding: bottomPadding,
                onAction: onAction,
                onDismiss: onDismiss
            )
        )
    }
}

private struct FloatingToastOverlayModifier: ViewModifier {
    let item: FloatingToastItem?
    let placement: FloatingToastPlacement
    let bottomPadding: CGFloat
    let onAction: (() -> Void)?
    let onDismiss: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false
    @State private var hasHoveredCurrent = false

    private struct TimerKey: Equatable {
        let id: String?
        let isHovered: Bool
    }

    func body(content: Content) -> some View {
        content
            .overlay(alignment: overlayAlignment) {
                ZStack {
                    if let item {
                        toastContainer(for: item)
                            .transition(toastTransition)
                    }
                }
                .animation(reduceMotion ? nil : Theme.gentleSpring, value: item)
            }
            .onChange(of: item?.id) { _, _ in
                isHovered = false
                hasHoveredCurrent = false
            }
            .task(id: TimerKey(id: item?.id, isHovered: isHovered)) {
                await scheduleAutoDismiss()
            }
    }

    private var overlayAlignment: Alignment {
        switch placement {
        case .topChrome, .belowChrome: .top
        case .bottom: .bottom
        }
    }

    @ViewBuilder
    private func toastContainer(for item: FloatingToastItem) -> some View {
        let pill = FloatingToastPill(
            item: item,
            placement: placement,
            onAction: onAction,
            onDismiss: onDismiss,
            onHoverChanged: handleHoverChanged
        )
        switch placement {
        case .topChrome:
            pill
                .padding(.horizontal, Theme.toastTopChromeHorizontalInset)
                .frame(height: Theme.chromeBarHeight)
        case .belowChrome:
            pill
                .padding(.horizontal, Theme.pagePadding)
                .padding(.top, Theme.chromeBarHeight + Theme.spacing8)
        case .bottom:
            pill
                .padding(.horizontal, Theme.pagePadding)
                .padding(.bottom, bottomPadding)
        }
    }

    private var toastTransition: AnyTransition {
        if reduceMotion {
            return .opacity
        }
        let edge: Edge = placement == .bottom ? .bottom : .top
        return .move(edge: edge).combined(with: .opacity)
    }

    private func handleHoverChanged(_ hovered: Bool) {
        isHovered = hovered
        if hovered {
            hasHoveredCurrent = true
        }
    }

    private func scheduleAutoDismiss() async {
        guard let item, let duration = item.autoDismissSeconds, !isHovered else {
            return
        }
        let delay = hasHoveredCurrent ? Theme.toastHoverResumeSeconds : duration
        try? await Task.sleep(for: .seconds(delay))
        guard !Task.isCancelled else { return }
        onDismiss()
    }
}

private struct FloatingToastPill: View {
    let item: FloatingToastItem
    let placement: FloatingToastPlacement
    let onAction: (() -> Void)?
    let onDismiss: () -> Void
    let onHoverChanged: (Bool) -> Void

    @Environment(\.colorSchemeContrast) private var contrast
    @State private var isCloseHovered = false

    private var shadowColor: Color {
        placement == .topChrome ? Theme.toastTopShadow : Theme.toastShadow
    }

    private var shadowRadius: CGFloat {
        placement == .topChrome ? Theme.toastTopShadowRadius : Theme.toastShadowRadius
    }

    private var shadowY: CGFloat {
        placement == .topChrome ? Theme.toastTopShadowY : Theme.toastShadowY
    }

    var body: some View {
        let shape = Capsule()

        HStack(alignment: .center, spacing: Theme.spacing8) {
            Image(systemName: item.tone.iconName)
                .font(Theme.fontBodyMedium)
                .foregroundStyle(item.tone.iconColor)
                .accessibilityHidden(true)

            Text(item.message)
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textPrimary)
                .monospacedDigit()
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)

            if let actionLabel = item.actionLabel, let onAction {
                Button(actionLabel, action: onAction)
                    .buttonStyle(TextButtonStyle(tint: Theme.accent))
                    .fixedSize()
            }

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(Theme.fontInlineIcon)
                    .foregroundStyle(
                        isCloseHovered
                            ? Theme.textPrimary
                            : Theme.textTertiary(for: contrast)
                    )
                    .frame(width: Theme.toastCloseSize, height: Theme.toastCloseSize)
                    .background(
                        isCloseHovered ? Theme.segmentedTrack : Color.clear,
                        in: Circle()
                    )
            }
            .buttonStyle(.plain)
            .padding(.leading, Theme.spacing2)
            .onReliableHover { isCloseHovered = $0 }
            .accessibilityLabel("关闭提示")
        }
        .padding(.leading, Theme.spacing12)
        .padding(.trailing, Theme.spacing8)
        .padding(.vertical, Theme.spacing6)
        .frame(minHeight: Theme.toastMinHeight)
        .background(item.tone.surfaceColor, in: shape)
        .overlay {
            shape.strokeBorder(
                item.tone.borderColor(for: contrast),
                lineWidth: Theme.hairlineWidth
            )
        }
        .shadow(color: shadowColor, radius: shadowRadius, x: 0, y: shadowY)
        .onReliableHover(perform: onHoverChanged)
        .frame(maxWidth: Theme.toastMaxWidth)
    }
}
