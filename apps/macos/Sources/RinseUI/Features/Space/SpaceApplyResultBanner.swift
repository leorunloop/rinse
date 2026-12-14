import AppKit
import RinseContract
import SwiftUI

/// 清理完成后的诚实汇总横幅；撤销后保留恢复结果。
struct SpaceApplyResultBanner: View {
    let report: SpaceApplyReport
    let rollback: RollbackReport?
    let review: ApplyReviewAdvice?
    let isBusy: Bool
    let onRollback: () -> Void
    let onOpenTrash: () -> Void
    let onDismiss: () -> Void

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        HStack(alignment: .center, spacing: Theme.spacing12) {
            statusIcon

            VStack(alignment: .leading, spacing: Theme.spacing2) {
                Text(headline)
                    .font(Theme.fontBodyMedium)
                    .foregroundStyle(Theme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)

                Text(detail)
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                    .fixedSize(horizontal: false, vertical: true)

                if let review {
                    Text(review.headline)
                        .font(Theme.fontMicro)
                        .foregroundStyle(Theme.textTertiary(for: contrast))
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(review.suggestions.prefix(3), id: \.self) { suggestion in
                        Text(suggestion)
                            .font(Theme.fontMicro)
                            .foregroundStyle(Theme.textTertiary(for: contrast))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            Spacer(minLength: Theme.spacing8)

            if rollback == nil, report.apply.canRollback {
                Button("撤销本次清理") {
                    onRollback()
                }
                .buttonStyle(TextButtonStyle())
                .disabled(isBusy)
                .help(isBusy ? "正在处理，请稍候" : "按清理日志逆序把文件放回原路径")
            }

            Button("打开废纸篓") {
                onOpenTrash()
            }
            .buttonStyle(SecondaryButtonStyle())

            Button {
                onDismiss()
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(IconButtonStyle())
            .help("收起结果横幅")
            .accessibilityLabel("收起结果横幅")
        }
        .padding(.horizontal, Theme.spacing16)
        .padding(.vertical, Theme.spacing12)
        .background(Theme.surface)
        .clipShape(RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous)
                .strokeBorder(Theme.cardBorder(for: contrast, isHovered: false))
        }
    }

    @ViewBuilder private var statusIcon: some View {
        if rollback != nil {
            Image(systemName: "arrow.uturn.backward.circle.fill")
                .font(Theme.fontCardIcon)
                .foregroundStyle(Theme.accent)
                .accessibilityHidden(true)
        } else {
            Image(systemName: "checkmark.circle.fill")
                .font(Theme.fontCardIcon)
                .foregroundStyle(Theme.safe)
                .accessibilityHidden(true)
        }
    }

    private var headline: String {
        if let rollback {
            return "已撤销本次清理：放回 \(DisplayFormat.groupedCount(rollback.restoredCount)) 项"
        }
        return "已将 \(DisplayFormat.groupedCount(report.apply.trashedCount)) 项移入废纸篓"
    }

    private var detail: String {
        if let rollback {
            let missed = rollback.skippedCount + rollback.failedCount
            return missed == 0
                ? "原路径与列表均已恢复"
                : "\(DisplayFormat.groupedCount(missed)) 项未能恢复，多为原路径已被重新创建"
        }
        let problems = report.apply.skippedCount + report.apply.failedCount
        let size = DisplayFormat.byteCount(report.apply.trashedBytes)
        let summary =
            "约 \(size) · 跳过 \(DisplayFormat.groupedCount(report.apply.skippedCount)) 项"
            + " · 失败 \(DisplayFormat.groupedCount(report.apply.failedCount)) 项"
            + (problems == 0 ? " · 可随时撤销" : "")
        guard report.apply.skippedCount > 0,
            let reason = report.apply.outcomes.first(where: { $0.status == .skipped })?.reason
        else {
            return summary
        }
        return "\(summary)；\(reason)"
    }
}

/// 打开当前用户的废纸篓。
enum SpaceTrash {
    @MainActor
    static func open() {
        let url = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".Trash")
        NSWorkspace.shared.open(url)
    }
}
