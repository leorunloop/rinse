import SwiftUI

/// 二次确认弹窗统一骨架：固定卡片宽度、标题区、业务明细、可撤销诚实说明与底部取消/确认操作栏。
struct ConfirmSheetScaffold<Content: View>: View {
    let title: String
    var subtitle: String? = nil
    let honestyNote: String
    let confirmLabel: String
    var confirmDisabled = false
    var isConfirming = false
    var sheetWidth: CGFloat = 520
    var sheetMaxHeight: CGFloat? = nil
    var accessibilityLabel: String? = nil
    let onCancel: () -> Void
    let onConfirm: () -> Void
    @ViewBuilder let content: () -> Content

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spacing16) {
            headline
            content()
            Text(honestyNote)
                .font(Theme.fontMicro)
                .foregroundStyle(Theme.textTertiary(for: contrast))
                .fixedSize(horizontal: false, vertical: true)
            Hairline(color: Theme.borderSubtle)
            actions
        }
        .padding(Theme.spacing24)
        .frame(width: sheetWidth)
        .frame(maxHeight: sheetMaxHeight)
        .background(Theme.surface)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilityLabel ?? title)
    }

    private var headline: some View {
        VStack(alignment: .leading, spacing: Theme.spacing6) {
            Text(title)
                .font(Theme.fontCardTitle)
                .foregroundStyle(Theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)

            if let subtitle {
                Text(subtitle)
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                    .monospacedDigit()
            }
        }
    }

    private var actions: some View {
        HStack(spacing: Theme.spacing12) {
            Spacer(minLength: 0)

            Button("取消", action: onCancel)
                .buttonStyle(SecondaryButtonStyle())
                .keyboardShortcut(.cancelAction)
                .disabled(isConfirming)

            Button(action: onConfirm) {
                if isConfirming {
                    ProgressView()
                        .controlSize(.small)
                        .tint(Theme.onAccent)
                } else {
                    Text(confirmLabel)
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .keyboardShortcut(.defaultAction)
            .disabled(confirmDisabled || isConfirming)
        }
    }
}
