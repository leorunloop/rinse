import RinseContract
import SwiftUI

/// 清理完成后的极简通栏结果条；正常无跳过/失败时保持单行，避免挤压下方双栏。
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
                HStack(alignment: .firstTextBaseline, spacing: Theme.spacing8) {
                    Text(headline)
                        .font(Theme.fontBodyMedium)
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)

                    if let inlineSummary {
                        Text(inlineSummary)
                            .font(Theme.fontCaption)
                            .foregroundStyle(Theme.textSecondary)
                            .monospacedDigit()
                            .lineLimit(1)
                    }
                }

                if let problemDetail {
                    Text(problemDetail)
                        .font(Theme.fontMicro)
                        .foregroundStyle(Theme.textTertiary(for: contrast))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: Theme.spacing8)

            if rollback == nil, report.apply.canRollback {
                Button("撤销", action: onRollback)
                    .buttonStyle(TextButtonStyle(tint: Theme.accent))
                    .disabled(isBusy)
                    .help(isBusy ? "正在处理，请稍候" : "按清理日志逆序把文件放回原路径")
            }

            Button("打开废纸篓", action: onOpenTrash)
                .buttonStyle(TextButtonStyle(tint: Theme.textSecondary))

            Button(action: onDismiss) {
                Image(systemName: "xmark")
            }
            .buttonStyle(IconButtonStyle())
            .help("收起结果条")
            .accessibilityLabel("收起结果条")
        }
        .padding(.horizontal, Theme.spacing16)
        .padding(.vertical, Theme.spacing8)
        .cardChrome(cornerRadius: Theme.radiusSurface, showsShadow: false)
    }

    @ViewBuilder private var statusIcon: some View {
        if rollback != nil {
            Image(systemName: "arrow.uturn.backward.circle.fill")
                .font(Theme.fontBody)
                .foregroundStyle(Theme.accent)
                .accessibilityHidden(true)
        } else {
            Image(systemName: "checkmark.circle.fill")
                .font(Theme.fontBody)
                .foregroundStyle(Theme.safe)
                .accessibilityHidden(true)
        }
    }

    private var headline: String {
        if let rollback {
            return "已撤销清理，放回 \(DisplayFormat.groupedCount(rollback.restoredCount)) 项"
        }
        return "已将 \(DisplayFormat.groupedCount(report.apply.trashedCount)) 项移入废纸篓"
    }

    private var inlineSummary: String? {
        guard rollback == nil else { return nil }
        return "· 释放 \(DisplayFormat.byteCount(report.apply.trashedBytes))"
    }

    private var problemDetail: String? {
        if let rollback {
            let missed = rollback.skippedCount + rollback.failedCount
            guard missed > 0 else { return nil }
            return "\(DisplayFormat.groupedCount(missed)) 项未能恢复，多为原路径已被重新创建。"
        }
        let skipped = report.apply.skippedCount
        let failed = report.apply.failedCount
        guard skipped > 0 || failed > 0 else { return nil }
        var parts: [String] = []
        if skipped > 0 { parts.append("跳过 \(DisplayFormat.groupedCount(skipped)) 项") }
        if failed > 0 { parts.append("失败 \(DisplayFormat.groupedCount(failed)) 项") }
        if let reason = report.apply.outcomes.first(where: { $0.status == .skipped })?.reason {
            parts.append(reason)
        } else if let review, !review.headline.isEmpty {
            parts.append(review.headline)
        }
        return parts.joined(separator: " · ")
    }
}
