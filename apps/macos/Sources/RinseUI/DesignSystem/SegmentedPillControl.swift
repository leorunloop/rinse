import SwiftUI

/// 内容区局部模式切换胶囊（如空间页四段视角、卸载页双模式、扫描结果三段标签、内存释放三段视图）：
/// 统一底槽、纯白滑动胶囊、可选数字计数、悬停微晕、高对比度描边、动效与无障碍选中态。
struct SegmentedPillControl<Option: Hashable>: View {
    let options: [Option]
    let selection: Option
    let title: (Option) -> String
    var count: ((Option) -> String?)? = nil
    var helpText: ((Option) -> String?)? = nil
    var horizontalPadding: CGFloat = Theme.spacing12
    var verticalPadding: CGFloat = Theme.spacing6
    let onSelect: (Option) -> Void

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hoveredOption: Option?
    @Namespace private var indicatorNamespace

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.self) { option in
                segmentButton(for: option)
            }
        }
        .padding(Theme.segmentedPadding)
        .background(Capsule().fill(Theme.segmentedTrack))
        .overlay {
            if contrast == .increased {
                Capsule().strokeBorder(Theme.borderHighContrast, lineWidth: Theme.hairlineWidth)
            }
        }
        .fixedSize()
        .animation(reduceMotion ? nil : Theme.navSpring, value: selection)
    }

    private func segmentButton(for option: Option) -> some View {
        let isSelected = selection == option
        let isHovered = hoveredOption == option && !isSelected

        return Button {
            if !isSelected {
                onSelect(option)
            }
        } label: {
            HStack(spacing: Theme.spacing4) {
                Text(title(option))
                    .foregroundStyle(isSelected || isHovered ? Theme.textPrimary : Theme.textSecondary)
                if let countText = count?(option) {
                    Text(countText)
                        .foregroundStyle(Theme.textTertiary(for: contrast))
                        .monospacedDigit()
                }
            }
            .font(Theme.fontCaption)
            .monospacedDigit()
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, verticalPadding)
            .background {
                if isSelected {
                    Capsule()
                        .fill(Theme.surface)
                        .matchedGeometryEffect(id: "segmentIndicator", in: indicatorNamespace)
                        .overlay {
                            if contrast == .increased {
                                Capsule().strokeBorder(
                                    Theme.borderHighContrast,
                                    lineWidth: Theme.hairlineWidth
                                )
                            }
                        }
                        .shadow(
                            color: Theme.segmentedThumbShadow,
                            radius: Theme.segmentedShadowRadius,
                            x: 0,
                            y: Theme.segmentedShadowY
                        )
                } else if isHovered {
                    Capsule().fill(Theme.segmentedHoverFill)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(PressedOpacityButtonStyle())
        .onReliableHover { hovering in
            if hovering {
                hoveredOption = option
            } else if hoveredOption == option {
                hoveredOption = nil
            }
        }
        .help(helpText?(option) ?? "")
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}
