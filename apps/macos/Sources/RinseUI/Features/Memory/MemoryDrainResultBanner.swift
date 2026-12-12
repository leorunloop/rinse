import RinseContract
import SwiftUI

/// 缓存回收后的紧凑横幅：一行关键前后变化，必要时补一行诚实说明。
struct MemoryDrainResultBanner: View {
    let result: MemoryDrainResult
    let onDismiss: () -> Void

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous)

        VStack(alignment: .leading, spacing: Theme.spacing2) {
            HStack(alignment: .center, spacing: Theme.spacing8) {
                Text(resultTitle)
                    .font(Theme.fontBodyMedium)
                    .foregroundStyle(titleColor)
                    .fixedSize()

                Text(summary)
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textSecondary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .layoutPriority(1)

                Spacer(minLength: Theme.spacing8)

                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                }
                .buttonStyle(IconButtonStyle())
                .accessibilityLabel("关闭回收结果")
            }

            if let note {
                Text(note)
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, Theme.spacing16)
        .padding(.vertical, Theme.spacing8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: shape)
        .overlay {
            shape.strokeBorder(
                Theme.cardBorder(for: contrast, isHovered: false),
                lineWidth: Theme.hairlineWidth
            )
        }
    }

    private var resultTitle: String {
        switch result.cacheReclaimStatus {
        case .cancelled: "已取消缓存回收"
        case .failed: "缓存回收未完成"
        case .succeeded: "缓存回收完成"
        }
    }

    private var titleColor: Color {
        switch result.cacheReclaimStatus {
        case .failed: Theme.danger
        case .cancelled, .succeeded: Theme.textPrimary
        }
    }

    private var summary: String {
        [
            "文件缓存 \(transition(result.before.fileCacheBytes, result.after.fileCacheBytes))",
            "已用 \(transition(result.before.usedBytes, result.after.usedBytes))",
            "压缩 \(transition(result.before.compressedBytes, result.after.compressedBytes))",
        ].joined(separator: " · ")
    }

    private var note: String? {
        switch result.cacheReclaimStatus {
        case .failed(let reason):
            return "系统缓存未清理：\(reason)"
        case .cancelled:
            return nil
        case .succeeded where result.freedUsedBytes == 0:
            return "已用内存未下降，文件缓存回收不保证已用内存一定减少。"
        case .succeeded:
            return nil
        }
    }

    private func transition(_ before: UInt64, _ after: UInt64) -> String {
        let beforeParts = DisplayFormat.byteParts(before)
        let afterParts = DisplayFormat.byteParts(after)
        if beforeParts.unit == afterParts.unit {
            return "\(beforeParts.value) → \(afterParts.value) \(afterParts.unit)"
        }
        return
            "\(beforeParts.value) \(beforeParts.unit) → "
            + "\(afterParts.value) \(afterParts.unit)"
    }
}
