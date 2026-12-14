import RinseContract
import SwiftUI

/// 目录透视的路径栏：返回上级、可点击路径段与当前目录物理总占用。
struct SpaceBreadcrumbBar: View {
    @Environment(\.colorSchemeContrast) private var contrast
    let breadcrumbs: [SpaceBreadcrumbItem]
    let totalAllocBytes: UInt64
    let canGoBack: Bool
    let onBack: () -> Void
    let onSelect: (SpaceBreadcrumbItem) -> Void

    var body: some View {
        HStack(spacing: Theme.spacing8) {
            Button(action: onBack) {
                Image(systemName: "chevron.left")
            }
            .buttonStyle(IconButtonStyle())
            .disabled(!canGoBack)
            .help("返回上级目录")
            .accessibilityLabel("返回上级目录")

            ScrollView(.horizontal) {
                HStack(spacing: Theme.spacing4) {
                    ForEach(Array(breadcrumbs.enumerated()), id: \.element.id) { index, item in
                        if index > 0 {
                            Image(systemName: "chevron.right")
                                .font(Theme.fontMicro)
                                .foregroundStyle(Theme.textTertiary(for: contrast))
                                .accessibilityHidden(true)
                        }
                        Button(item.name) {
                            onSelect(item)
                        }
                        .buttonStyle(.plain)
                        .font(Theme.fontCaption)
                        .foregroundStyle(
                            index == breadcrumbs.count - 1
                                ? Theme.textPrimary
                                : Theme.textSecondary
                        )
                        .lineLimit(1)
                    }
                }
            }
            .scrollIndicators(.never)

            Spacer(minLength: Theme.spacing8)

            Text(DisplayFormat.byteCount(totalAllocBytes))
                .font(Theme.fontTableNumber)
                .foregroundStyle(Theme.textTertiary(for: contrast))
                .monospacedDigit()
                .lineLimit(1)
        }
        .frame(minHeight: Theme.spacing28)
    }
}
