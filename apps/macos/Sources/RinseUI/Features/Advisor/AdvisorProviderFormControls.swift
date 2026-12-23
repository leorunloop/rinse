import RinseContract
import SwiftUI

/// 供应商表单的复用输入控件集合，保持 `AdvisorProviderEditorPane` 职责单一。
struct AdvisorFormFieldColumn<Content: View>: View {
    let title: String
    var note: String?
    @ViewBuilder let content: () -> Content

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spacing6) {
            HStack(spacing: Theme.spacing6) {
                Text(title)
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textSecondary)
                if let note, !note.isEmpty {
                    Spacer(minLength: Theme.spacing8)
                    Text(note)
                        .font(Theme.fontMicro)
                        .foregroundStyle(Theme.textTertiary(for: contrast))
                }
            }
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct AdvisorInputWell<Content: View>: View {
    static var height: CGFloat { 36 }

    var fill: Color = Theme.surface
    @ViewBuilder let content: () -> Content

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        content()
            .padding(.horizontal, Theme.spacing12)
            .frame(maxWidth: .infinity, minHeight: Self.height, alignment: .leading)
            .background(fill, in: RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous)
                    .strokeBorder(Theme.inputBorder(for: contrast), lineWidth: Theme.hairlineWidth)
            }
    }
}

struct AdvisorPlainTextWell: View {
    let placeholder: String
    @Binding var text: String
    var fill: Color = Theme.surface

    var body: some View {
        AdvisorInputWell(fill: fill) {
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(Theme.fontBody)
                .foregroundStyle(Theme.textPrimary)
        }
    }
}

struct AdvisorDialectSegment: View {
    @Binding var selection: AIProtocolDialect

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var segmentNamespace
    @State private var hoveredDialect: AIProtocolDialect?

    var body: some View {
        HStack(spacing: Theme.spacing4) {
            ForEach(AIProtocolDialect.allCases, id: \.self) { dialect in
                let isSelected = selection == dialect
                let isHovered = hoveredDialect == dialect && !isSelected
                Button {
                    selection = dialect
                } label: {
                    Text(dialect.title)
                        .font(isSelected ? Theme.fontBodyMedium : Theme.fontCaption)
                        .foregroundStyle(
                            isSelected || isHovered ? Theme.textPrimary : Theme.textSecondary
                        )
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, Theme.spacing6)
                        .background {
                            if isSelected {
                                RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous)
                                    .fill(Theme.surface)
                                    .shadow(
                                        color: Theme.segmentedThumbShadow,
                                        radius: Theme.segmentedShadowRadius,
                                        x: 0,
                                        y: Theme.segmentedShadowY
                                    )
                                    .matchedGeometryEffect(
                                        id: "active-dialect-thumb",
                                        in: segmentNamespace
                                    )
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onReliableHover { hovering in
                    if hovering {
                        hoveredDialect = dialect
                    } else if hoveredDialect == dialect {
                        hoveredDialect = nil
                    }
                }
                .accessibilityAddTraits(isSelected ? [.isSelected] : [])
            }
        }
        .padding(Theme.spacing4)
        .background(
            Theme.cardControlFill,
            in: RoundedRectangle(cornerRadius: Theme.radiusChip + 2, style: .continuous)
        )
        .overlay {
            if contrast == .increased {
                RoundedRectangle(cornerRadius: Theme.radiusChip + 2, style: .continuous)
                    .strokeBorder(Theme.borderHighContrast, lineWidth: Theme.hairlineWidth)
            }
        }
        .animation(
            reduceMotion ? nil : Theme.navSpring,
            value: selection
        )
    }
}

struct AdvisorTimeoutControl: View {
    @Binding var timeoutSeconds: Int

    var body: some View {
        AdvisorInputWell {
            HStack(spacing: Theme.spacing4) {
                stepButton("minus", label: "减少超时秒数") {
                    timeoutSeconds = max(5, timeoutSeconds - 5)
                }
                Spacer()
                Text("\(timeoutSeconds) 秒")
                    .font(Theme.fontBodyMedium)
                    .monospacedDigit()
                    .foregroundStyle(Theme.textPrimary)
                Spacer()
                stepButton("plus", label: "增加超时秒数") {
                    timeoutSeconds = min(180, timeoutSeconds + 5)
                }
            }
        }
    }

    private func stepButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(Theme.fontMicro)
        }
        .buttonStyle(IconButtonStyle())
        .accessibilityLabel(label)
    }
}
