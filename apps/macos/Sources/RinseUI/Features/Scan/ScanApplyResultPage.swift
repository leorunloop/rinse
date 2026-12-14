import RinseContract
import SwiftUI

/// 清理结束后的独立结果页：左对齐摘要与扫描结果页同源，右侧直接给出下一步动作。
///
/// 页面不再自带返回按钮：顶栏的 `‹` 与 `Esc` 统一回到扫描结果列表。
struct ScanApplyResultPage: View {
    @Environment(\.colorSchemeContrast) private var contrast

    private static let badgeSize: CGFloat = 32
    private static let summaryMaxWidth: CGFloat = 920
    private static let completionCardMaxWidth: CGFloat = 560
    private static let summarySpacing: CGFloat = 24
    private static let pageInset: CGFloat = 24

    let report: ApplyReport
    /// 离线复核建议：没有可用建议时仍展示原有完成态。
    let review: ApplyReviewAdvice?
    /// 扫描根：路径列用它显示 `Caches/Google` 这样的短路径。
    let home: String
    /// 直接重试本批未移出的条目。
    let onRetry: () -> Void
    let onRollback: () -> Void
    let onOpenTrash: () -> Void
    let onDone: () -> Void

    var body: some View {
        // 单次渲染只派生一次遗留行与跳过摘要，避免各子视图重复计算。
        let rows = ApplyProblemRow.rows(for: report)
        let digest = ApplySkipDigest.digest(of: report.outcomes)

        VStack(spacing: 0) {
            summary(problemCount: rows.count, digest: digest)
                .frame(maxWidth: Self.summaryMaxWidth, alignment: .leading)
                .padding(.bottom, Self.summarySpacing)

            if rows.isEmpty {
                completionCard
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ApplyProblemTable(
                    rows: rows,
                    labelHeader: "占用应用 / 原因",
                    home: home
                )
                .frame(maxWidth: Self.summaryMaxWidth, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .padding(.horizontal, Theme.spacing32)
        .padding(.vertical, Self.pageInset)
        .background(Theme.background)
        .onExitCommand {
            onDone()
        }
    }

    /// 左对齐摘要 + 右侧动作：与 `ScanSummaryHero` 同一套建筑网格。
    private func summary(problemCount: Int, digest: [ApplySkipDigest.Category]) -> some View {
        let title = primaryTitle(problemCount: problemCount, digest: digest)
        let detail = subtitle(digest: digest)

        return HStack(alignment: .center, spacing: Theme.spacing16) {
            HStack(alignment: .center, spacing: Theme.spacing12) {
                statusBadge

                VStack(alignment: .leading, spacing: Theme.spacing4) {
                    titleLine(title: title, problemCount: problemCount)

                    Text(detail)
                        .font(Theme.fontCaption)
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(title)。\(detail)")

            Spacer(minLength: Theme.spacing16)

            actionCluster(hasProblems: problemCount > 0)
        }
    }

    /// 柔底圆角徽章：语义色只出现在图标与淡底上，不再是整块实心大圆球。
    private var statusBadge: some View {
        let tint = movedAnything ? Theme.safe : Theme.caution

        return ZStack {
            RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous)
                .fill(tint.opacity(Theme.tintFillOpacity))

            Image(systemName: movedAnything ? "checkmark" : "exclamationmark")
                .font(Theme.fontCardIcon)
                .foregroundStyle(tint)
        }
        .frame(width: Self.badgeSize, height: Self.badgeSize)
        .accessibilityHidden(true)
    }

    /// 主标题只出现一次；有移出时把体积与遗留数量并到同一基线。
    private func titleLine(title: String, problemCount: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.spacing8) {
            Text(title)
                .font(Theme.fontTitle)
                .foregroundStyle(Theme.textPrimary)

            if movedAnything {
                Text("约 \(trashedBytes)")
                    .font(Theme.fontReadout)
                    .foregroundStyle(Theme.accent)
                    .monospacedDigit()

                if problemCount > 0 {
                    Text("· \(problemCount) 项未移出")
                        .font(Theme.fontCaption)
                        .foregroundStyle(Theme.textTertiary(for: contrast))
                        .monospacedDigit()
                }
            }
        }
    }

    /// 有遗留项时：主按钮直接重试，撤销与废纸篓降为次级文字入口。
    @ViewBuilder
    private func actionCluster(hasProblems: Bool) -> some View {
        if hasProblems {
            VStack(alignment: .trailing, spacing: Theme.spacing8) {
                Button("重试清理") {
                    onRetry()
                }
                .buttonStyle(PrimaryButtonStyle())
                .help("重新尝试清理这些未移出的条目")

                if movedAnything, report.canRollback {
                    HStack(spacing: Theme.spacing12) {
                        Button("撤销") {
                            onRollback()
                        }
                        .buttonStyle(TextButtonStyle())
                        .help("按清理日志把已移出的文件放回")

                        Button("打开废纸篓") {
                            onOpenTrash()
                        }
                        .buttonStyle(TextButtonStyle())
                        .help("在 Finder 中打开废纸篓")
                    }
                }
            }
        }
    }

    /// 全部移出、没有遗留项时，用一张居中的陶瓷卡承接完成感与快捷操作。
    private var completionCard: some View {
        VStack(spacing: Theme.spacing12) {
            Image(systemName: "checkmark.seal.fill")
                .font(Theme.fontMessageIcon)
                .foregroundStyle(Theme.safe)
                .accessibilityHidden(true)

            Text("全部清理完成")
                .font(Theme.fontTitle)
                .foregroundStyle(Theme.textPrimary)

            Text("\(trashedCount) 项 · 约 \(trashedBytes)")
                .font(Theme.fontReadout)
                .foregroundStyle(Theme.textSecondary)
                .monospacedDigit()

            if let review {
                VStack(spacing: Theme.spacing4) {
                    Text(review.headline)
                        .font(Theme.fontCaption)
                        .foregroundStyle(Theme.textPrimary)
                    ForEach(review.suggestions.prefix(3), id: \.self) { suggestion in
                        Text(suggestion)
                            .font(Theme.fontCaption)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: Self.completionCardMaxWidth)
            }

            HStack(spacing: Theme.spacing8) {
                if report.canRollback {
                    Button("撤销本次清理") {
                        onRollback()
                    }
                    .buttonStyle(TextButtonStyle())
                    .help("按清理日志把已移出的文件放回")
                }

                Button("打开废纸篓") {
                    onOpenTrash()
                }
                .buttonStyle(SecondaryButtonStyle())
                .help("在 Finder 中打开废纸篓")

                Button("返回结果") {
                    onDone()
                }
                .buttonStyle(PrimaryButtonStyle())
            }
            .padding(.top, Theme.spacing8)
        }
        .padding(Theme.spacing32)
        .frame(maxWidth: Self.completionCardMaxWidth)
        .background(Theme.surface)
        .clipShape(RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous)
                .strokeBorder(Theme.cardBorder(for: contrast, isHovered: false), lineWidth: Theme.hairlineWidth)
        )
        .shadow(
            color: Theme.cardShadow,
            radius: Theme.cardShadowRadius,
            x: 0,
            y: Theme.cardShadowY
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("全部清理完成，\(trashedCount) 项，约 \(trashedBytes)")
    }

    private func primaryTitle(problemCount: Int, digest: [ApplySkipDigest.Category]) -> String {
        if movedAnything {
            return "已将 \(trashedCount) 项移入废纸篓"
        }
        guard digest.count == 1, let first = digest.first else {
            return "\(problemCount) 项未移出"
        }
        switch first.kind {
        case .inUse: return "\(problemCount) 项因被占用未移出"
        case .vanished: return "\(problemCount) 项在扫描后已不存在"
        case .symlink: return "\(problemCount) 项已变成符号链接"
        case .other: return "\(problemCount) 项未移出"
        }
    }

    private func subtitle(digest: [ApplySkipDigest.Category]) -> String {
        if movedAnything {
            return "文件位于系统废纸篓，随时可撤销或前往清空以释放磁盘空间"
        }
        if digest.count == 1, digest.first?.kind == .inUse {
            return "退出正在运行的用户应用后可重试；系统后台服务占用的目录建议跳过"
        }
        return "这些项目在动手前被安全校验拦下，逐条原因见下方表格"
    }

    private var movedAnything: Bool {
        report.trashedCount > 0
    }

    private var trashedCount: String {
        DisplayFormat.groupedCount(report.trashedCount)
    }

    private var trashedBytes: String {
        DisplayFormat.byteCount(report.trashedBytes)
    }
}
