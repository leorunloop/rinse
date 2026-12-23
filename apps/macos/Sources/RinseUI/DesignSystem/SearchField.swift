import SwiftUI

/// 统一紧凑搜索框：支持圆角矩形（侧栏/列表）与胶囊（工具条）两种规格，内置清空按钮与悬停态。
struct SearchField: View {
    enum Style {
        case roundedRect
        case capsule
    }

    let placeholder: String
    @Binding var text: String
    var style: Style = .roundedRect
    var clearLabel = "清空搜索"

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isClearHovered = false

    var body: some View {
        HStack(spacing: Theme.spacing6) {
            Image(systemName: "magnifyingglass")
                .font(style == .capsule ? Theme.fontMicro : Theme.fontInlineIcon)
                .foregroundStyle(Theme.textTertiary(for: contrast))
                .accessibilityHidden(true)

            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(style == .capsule ? Theme.fontCaption : Theme.fontBody)
                .foregroundStyle(Theme.textPrimary)

            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(Theme.fontMicro)
                        .foregroundStyle(
                            isClearHovered ? Theme.textPrimary : Theme.textTertiary(for: contrast)
                        )
                }
                .buttonStyle(PressedOpacityButtonStyle())
                .onReliableHover { isClearHovered = $0 }
                .animation(
                    reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration),
                    value: isClearHovered
                )
                .help(clearLabel)
                .accessibilityLabel(clearLabel)
            }
        }
        .padding(.horizontal, Theme.spacing8)
        .padding(.vertical, style == .capsule ? 0 : Theme.spacing6)
        .frame(height: style == .capsule ? Theme.spacing28 : nil)
        .background {
            if style == .capsule {
                Capsule().fill(Theme.segmentedTrack)
            } else {
                RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous)
                    .fill(Theme.surfaceSubtle)
            }
        }
        .overlay {
            if style == .roundedRect {
                RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous)
                    .strokeBorder(
                        contrast == .increased ? Theme.borderHighContrast : Theme.borderSubtle,
                        lineWidth: Theme.hairlineWidth
                    )
            } else if contrast == .increased {
                Capsule().strokeBorder(Theme.borderHighContrast, lineWidth: Theme.hairlineWidth)
            }
        }
    }
}
