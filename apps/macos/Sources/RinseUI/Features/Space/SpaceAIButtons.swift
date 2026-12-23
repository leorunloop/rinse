import RinseContract
import SwiftUI

/// `SpaceAIViews` 复用的轻量悬停与按压反馈按钮组件。
struct SpaceAIFilterChipButton: View {
    let title: String
    let isActive: Bool
    let action: () -> Void

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Theme.fontMicro)
                .monospacedDigit()
                .foregroundStyle(
                    isActive || isHovered ? Theme.textPrimary : Theme.textTertiary(for: contrast)
                )
                .padding(.horizontal, Theme.spacing8)
                .padding(.vertical, Theme.spacing4)
                .background(
                    isActive ? Theme.surface : (isHovered ? Theme.segmentedHoverFill : Color.clear),
                    in: Capsule()
                )
                .overlay {
                    if isActive {
                        Capsule()
                            .strokeBorder(Theme.border(for: contrast), lineWidth: Theme.hairlineWidth)
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(PressedOpacityButtonStyle())
        .fixedSize()
        .onReliableHover { isHovered = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration), value: isHovered)
        .accessibilityAddTraits(isActive ? [.isSelected] : [])
    }
}

struct SpaceAIActionPlanPill: View {
    let group: SpaceActionPlanGroup
    let action: () -> Void

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.spacing4) {
                Text(group.title)
                    .foregroundStyle(Theme.textPrimary)
                Text("\(group.entryIDs.count) 项 · \(DisplayFormat.byteCount(group.totalBytes))")
                    .foregroundStyle(Theme.textSecondary)
                    .monospacedDigit()
                Text("选中")
                    .foregroundStyle(Theme.accent)
            }
            .font(Theme.fontMicro)
            .padding(.horizontal, Theme.spacing8)
            .padding(.vertical, Theme.spacing4)
            .background(isHovered ? Theme.surfaceSubtle : Theme.surface, in: Capsule())
            .overlay {
                Capsule()
                    .strokeBorder(
                        isHovered
                            ? Theme.accent.opacity(Theme.bannerBorderOpacity)
                            : Theme.border(for: contrast),
                        lineWidth: Theme.hairlineWidth
                    )
            }
            .contentShape(Capsule())
        }
        .buttonStyle(PressedOpacityButtonStyle())
        .fixedSize()
        .onReliableHover { isHovered = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration), value: isHovered)
        .help("将「\(group.title)」中的 \(group.entryIDs.count) 项加入待清理清单")
    }
}

struct SpaceAIIconRefreshButton: View {
    let isAnalyzing: Bool
    var isDisabled = false
    let helpText: String
    let accessibilityLabel: String
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Group {
                if isAnalyzing {
                    ProgressView()
                        .controlSize(.mini)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .font(Theme.fontMicro)
                        .foregroundStyle(
                            isHovered && !isDisabled ? Theme.textPrimary : Theme.textSecondary
                        )
                }
            }
            .frame(width: Theme.spacing24, height: Theme.spacing24)
            .background(
                isHovered && !isDisabled ? Theme.segmentedTrack : Color.clear,
                in: RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(PressedOpacityButtonStyle())
        .disabled(isDisabled)
        .onReliableHover { isHovered = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration), value: isHovered)
        .help(helpText)
        .accessibilityLabel(accessibilityLabel)
    }
}
