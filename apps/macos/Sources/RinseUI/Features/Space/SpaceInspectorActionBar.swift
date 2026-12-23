import RinseContract
import SwiftUI

/// 空间右侧检查器底部行动栏：快速查看、Finder、加入待清理/取消选择或移入废纸篓。
/// 所有按钮均具备一致的悬停、按压与高对比度反馈。
struct SpaceInspectorActionBar: View {
    let entry: SpaceEntry
    let isStaged: Bool
    let hasStagedItems: Bool
    let canStage: Bool
    let isApplying: Bool
    let onPreview: (SpaceEntry) -> Void
    let onReveal: (SpaceEntry) -> Void
    let onTrash: (SpaceEntry) -> Void
    let onToggleStage: (SpaceEntry) -> Void

    var body: some View {
        HStack(spacing: Theme.spacing8) {
            if entry.kind != .dir {
                InspectorSecondarySurfaceButton(
                    width: Theme.spaceInspectorButtonHeight,
                    helpText: "快速查看 (空格)",
                    accessibilityLabel: "快速查看"
                ) {
                    onPreview(entry)
                } label: {
                    Image(systemName: "eye")
                        .font(Theme.fontCaption)
                }
            }

            InspectorSecondarySurfaceButton(
                minWidth: entry.kind == .dir
                    ? Theme.spaceInspectorFinderMinWidth
                    : Theme.spaceInspectorFileFinderMinWidth,
                horizontalPadding: Theme.spacing8,
                helpText: "在 Finder 中显示"
            ) {
                onReveal(entry)
            } label: {
                Label("Finder", systemImage: "arrow.up.forward.square")
                    .font(Theme.fontCaption)
            }

            if hasStagedItems {
                InspectorSecondarySurfaceButton(
                    expandsWidth: true,
                    isDisabled: !canStage || isApplying
                ) {
                    onToggleStage(entry)
                } label: {
                    Label(
                        isStaged ? "取消选择" : "加入待清理",
                        systemImage: isStaged ? "minus.circle" : "plus.circle"
                    )
                    .font(Theme.fontCaption)
                }
            } else {
                InspectorPrimarySurfaceButton(
                    isDisabled: !canStage || isApplying
                ) {
                    onTrash(entry)
                } label: {
                    Label("移入废纸篓", systemImage: "trash")
                        .font(Theme.fontAction)
                }
            }
        }
    }
}

private struct InspectorSecondarySurfaceButton<Label: View>: View {
    var width: CGFloat?
    var minWidth: CGFloat?
    var expandsWidth = false
    var horizontalPadding: CGFloat = 0
    var isDisabled = false
    var helpText: String?
    var accessibilityLabel: String?
    let action: () -> Void
    @ViewBuilder let label: () -> Label

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.radiusSurface, style: .continuous)
        let activeHover = isHovered && !isDisabled

        Button(action: action) {
            label()
                .foregroundStyle(Theme.textPrimary)
                .padding(.horizontal, horizontalPadding)
                .frame(
                    minWidth: minWidth,
                    maxWidth: expandsWidth ? .infinity : nil,
                    minHeight: Theme.spaceInspectorButtonHeight
                )
                .frame(width: width, height: width != nil ? Theme.spaceInspectorButtonHeight : nil)
                .background(activeHover ? Theme.surfaceRaised : Theme.segmentedTrack, in: shape)
                .overlay {
                    shape.strokeBorder(
                        activeHover || contrast == .increased
                            ? Theme.border(for: contrast)
                            : Color.clear,
                        lineWidth: Theme.hairlineWidth
                    )
                }
                .contentShape(shape)
        }
        .buttonStyle(PressedOpacityButtonStyle(scalesOnPress: true))
        .disabled(isDisabled)
        .opacity(isDisabled ? Theme.disabledOpacity : 1)
        .onReliableHover { isHovered = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration), value: activeHover)
        .help(helpText ?? "")
        .accessibilityLabel(accessibilityLabel ?? "")
    }
}

private struct InspectorPrimarySurfaceButton<Label: View>: View {
    var isDisabled = false
    let action: () -> Void
    @ViewBuilder let label: () -> Label

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.radiusSurface, style: .continuous)
        let activeHover = isHovered && !isDisabled

        Button(action: action) {
            label()
                .foregroundStyle(Theme.onAccent)
                .frame(maxWidth: .infinity, minHeight: Theme.spaceInspectorButtonHeight)
                .background(
                    Theme.accent.opacity(activeHover ? Theme.buttonHoverOpacity : 1),
                    in: shape
                )
                .overlay {
                    if contrast == .increased {
                        shape.strokeBorder(Theme.borderHighContrast, lineWidth: Theme.hairlineWidth)
                    }
                }
                .shadow(
                    color: !isDisabled ? Theme.accent.opacity(Theme.accentGlowOpacity) : .clear,
                    radius: activeHover ? Theme.accentGlowHoverRadius : Theme.accentGlowRadius,
                    x: 0,
                    y: activeHover ? Theme.accentGlowHoverY : Theme.accentGlowY
                )
                .contentShape(shape)
        }
        .buttonStyle(PressedOpacityButtonStyle(scalesOnPress: true))
        .disabled(isDisabled)
        .opacity(isDisabled ? Theme.disabledOpacity : 1)
        .onReliableHover { isHovered = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration), value: activeHover)
    }
}
