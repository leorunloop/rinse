import RinseContract
import SwiftUI

/// 结果区底部的暂存栏：零默认勾选，选中后才浮现。
struct SpaceStagingBar: View {
    @Bindable var space: SpaceViewModel

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: Theme.spacing12) {
            Image(systemName: "tray.and.arrow.down")
                .font(Theme.fontCardIcon)
                .foregroundStyle(Theme.accent)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: Theme.spacing2) {
                Text(
                    "已暂存 \(DisplayFormat.groupedCount(UInt64(space.effectiveStagedEntries.count))) 项"
                        + " · 预计释放 \(DisplayFormat.byteCount(space.stagedAllocBytes))"
                )
                .font(Theme.fontBodyMedium)
                .foregroundStyle(Theme.textPrimary)
                .monospacedDigit()

                Text("移入系统废纸篓，完成后可随时撤销")
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
            }

            Spacer(minLength: Theme.spacing8)

            Button("清空") {
                space.clearStaging()
            }
            .buttonStyle(SecondaryButtonStyle())
            .disabled(space.isApplying)

            Button {
                space.requestApply()
            } label: {
                if space.isApplying {
                    ProgressView()
                        .controlSize(.small)
                        .tint(Theme.onAccent)
                } else {
                    Text("审阅并移入废纸篓")
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(space.isApplying)
        }
        .padding(.horizontal, Theme.spacing16)
        .padding(.vertical, Theme.spacing12)
        .background(Theme.surface)
        .clipShape(RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous)
                .strokeBorder(Theme.cardBorder(for: contrast, isHovered: isHovered))
        }
        .shadow(
            color: isHovered ? Theme.cardShadowHover : Theme.cardShadow,
            radius: Theme.cardShadowRadius,
            x: 0,
            y: Theme.cardShadowY
        )
        .onReliableHover { isHovered = $0 }
        .animation(reduceMotion ? nil : Theme.gentleSpring, value: isHovered)
        .transition(
            reduceMotion
                ? .opacity
                : .move(edge: .bottom).combined(with: .opacity)
        )
    }
}
