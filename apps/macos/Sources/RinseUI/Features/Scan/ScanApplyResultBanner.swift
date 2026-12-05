import RinseContract
import SwiftUI

/// 清理完成后的结果条：一行说清结果 + 撤销/废纸篓入口 + 未移出明细的入口。
///
/// 措辞上有一条硬规矩：**绝不说「已释放 X GB 磁盘空间」**。
/// 文件只是移进了废纸篓，磁盘空间要等用户清空废纸篓才真正释放。
///
/// 版面上也有一条硬规矩：**结果条只占一行摘要**。十几条未移出明细一旦铺在页面里，
/// 就会把下方的工作台整个顶出屏幕；明细属于 [`ScanApplyProblemSheet`]。
struct ScanApplyResultBanner: View {
    @Environment(\.colorSchemeContrast) private var contrast

    /// 清理完成：展示三分类计数与撤销入口。
    let report: ApplyReport?
    /// 撤销完成：展示恢复结果。
    let rollback: RollbackReport?
    /// 失败原因（清理或撤销整体失败）。
    let failure: String?
    /// 正在清理或撤销：此时按钮置灰而不是整条消失。
    let isBusy: Bool
    let onRollback: () -> Void
    let onOpenTrash: () -> Void
    let onDismiss: () -> Void

    /// 未移出/未恢复明细面板是否可见。
    @State private var isShowingProblems = false

    init(
        report: ApplyReport?,
        rollback: RollbackReport?,
        failure: String?,
        isBusy: Bool,
        onRollback: @escaping () -> Void,
        onOpenTrash: @escaping () -> Void,
        onDismiss: @escaping () -> Void
    ) {
        self.report = report
        self.rollback = rollback
        self.failure = failure
        self.isBusy = isBusy
        self.onRollback = onRollback
        self.onOpenTrash = onOpenTrash
        self.onDismiss = onDismiss
    }

    var body: some View {
        Group {
            if let report, usesSuccessStrip {
                successStrip(report)
            } else {
                content
            }
        }
        .padding(.horizontal, Theme.spacing16)
        .padding(.vertical, usesSuccessStrip ? Theme.spacing8 : Theme.spacing12)
        .background(Theme.surfaceSubtle)
        .clipShape(RoundedRectangle(cornerRadius: Theme.radiusSurface, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.radiusSurface, style: .continuous)
                .strokeBorder(Theme.cardBorder(for: contrast, isHovered: false), lineWidth: Theme.hairlineWidth)
        )
        .sheet(isPresented: $isShowingProblems) {
            ScanApplyProblemSheet(
                title: problemSheetTitle,
                subtitle: problemSheetSubtitle,
                labelHeader: rollback == nil ? "占用应用 / 原因" : "原因",
                pathTitle: rollback == nil ? "未移出路径" : "未恢复路径",
                rows: problemRows
            )
        }
    }

    /// 清理成功且有实际移出时，结果条只留一行「已清理 + 撤销」。
    ///
    /// 摘要、废纸篓与未移出明细都在独立的 ``ScanApplySuccessPage`` 里；
    /// 关掉成功面板之后，主页面只需要保留撤销这条安全退路。
    private var usesSuccessStrip: Bool {
        report != nil && rollback == nil && failure == nil && (report?.trashedCount ?? 0) > 0
    }

    private func successStrip(_ report: ApplyReport) -> some View {
        HStack(spacing: Theme.spacing8) {
            Image(systemName: "checkmark.circle.fill")
                .font(Theme.fontInlineIcon)
                .foregroundStyle(Theme.safe)
                .accessibilityHidden(true)

            Text(
                "已清理 \(DisplayFormat.groupedCount(report.trashedCount)) 项"
                    + "（约 \(DisplayFormat.byteCount(report.trashedBytes))）"
            )
            .font(Theme.fontCaption)
            .foregroundStyle(Theme.textSecondary)
            .monospacedDigit()

            Spacer(minLength: Theme.spacing8)

            Button("撤销") {
                onRollback()
            }
            .buttonStyle(.plain)
            .font(Theme.fontCaption)
            .foregroundStyle(Theme.accent)
            .disabled(isBusy)
            .help(isBusy ? "正在处理，请稍候" : "按清理日志逆序把文件放回原路径")

            closeButton
        }
    }

    private var closeButton: some View {
        Button {
            onDismiss()
        } label: {
            Image(systemName: "xmark")
                .font(Theme.fontInlineIcon)
                .foregroundStyle(Theme.textTertiary(for: contrast))
        }
        .buttonStyle(.plain)
        .help("收起结果条")
        .accessibilityLabel("收起结果条")
    }

    private var content: some View {
        HStack(alignment: .center, spacing: Theme.spacing12) {
            statusIcon

            VStack(alignment: .leading, spacing: Theme.spacing2) {
                Text(headline)
                    .font(Theme.fontBodyMedium)
                    .foregroundStyle(Theme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)

                if let detail {
                    Text(detail)
                        .font(Theme.fontMicro)
                        .foregroundStyle(Theme.textTertiary(for: contrast))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: Theme.spacing8)

            actions
        }
    }

    @ViewBuilder
    private var statusIcon: some View {
        if failure != nil {
            Image(systemName: "exclamationmark.circle.fill")
                .font(Theme.fontCardIcon)
                .foregroundStyle(Theme.danger)
                .accessibilityHidden(true)
        } else if rollback != nil {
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

    /// 一句话说清发生了什么。绝不夸大成「释放了空间」。
    private var headline: String {
        if let failure {
            return "清理未能完成：\(failure)"
        }
        if let rollback {
            let restored = DisplayFormat.groupedCount(rollback.restoredCount)
            if rollback.skippedCount == 0 && rollback.failedCount == 0 {
                return "已放回 \(restored) 项至原路径"
            }
            return "已放回 \(restored) 项；\(rollback.skippedCount + rollback.failedCount) 项未能恢复"
        }
        guard let report else { return "" }
        let trashed = DisplayFormat.groupedCount(report.trashedCount)

        // 一项都没成功时，标题就该说清「没清掉」以及为什么，而不是先报一个 0 项。
        if report.trashedCount == 0, let first = skipDigest.first {
            return "没有清理任何内容：\(first.headline)"
        }

        let size = DisplayFormat.byteCount(report.trashedBytes)
        return "已将 \(trashed) 项（约 \(size)）移入废纸篓"
    }

    /// 归类后的跳过原因，供摘要与明细面板共用。
    private var skipDigest: [ApplySkipDigest.Category] {
        ApplySkipDigest.digest(of: report?.outcomes ?? [])
    }

    /// 补充说明：一行说清未移出的规模与主要对象，具体原因交给明细面板。
    private var detail: String? {
        if failure != nil { return nil }
        if let rollback {
            guard !rollback.problemOutcomes.isEmpty else { return "原路径已恢复，列表也已复原" }
            return "未恢复的多为原路径已被应用重新创建，为避免覆盖已安全跳过"
        }
        guard let report else { return nil }
        let problems = report.skippedCount + report.failedCount
        guard problems > 0 else {
            return "可撤销，或前往废纸篓清空以真正释放磁盘空间"
        }

        let digest = skipDigest
        guard let first = digest.first else {
            return "其中 \(problems) 项未移出，展开明细可以看到具体原因"
        }
        if first.affected.isEmpty {
            return "\(problems) 项未移出，展开明细可以看到具体原因"
        }
        return "\(problems) 项未移出，涉及 \(summarized(first.affected))。"
    }

    /// 顶部摘要只列前四个应用名，其余折成「等 N 个应用」。
    ///
    /// 完整名单在明细面板的右栏逐行给出：顶部再铺二十个名字只会把说明撑成三行。
    private func summarized(_ names: [String]) -> String {
        let limit = 4
        guard names.count > limit else { return names.joined(separator: "、") }
        return "\(names.prefix(limit).joined(separator: "、")) 等 \(names.count) 个应用"
    }

    /// 明细面板的标题与说明：撤销态与清理态各用一套文案。
    private var problemSheetTitle: String {
        if rollback != nil {
            return "未能恢复的 \(problemRows.count) 项"
        }
        return "未移出的 \(problemRows.count) 项"
    }

    private var problemSheetSubtitle: String {
        if rollback != nil {
            return "未恢复的多为原路径已被应用重新创建。为避免覆盖用户的新数据，这些条目已安全跳过。"
        }
        let digest = skipDigest
        guard let first = digest.first else {
            return "逐条查看每项的完整原因。"
        }
        // 多种原因混在一起时，只给某一类的建议会误导：让右栏逐条说明。
        if digest.count > 1 {
            return "这些项目在动手前被安全校验拦下，逐条原因见右栏。"
        }
        return first.advice
    }

    private var actions: some View {
        HStack(spacing: Theme.spacing8) {
            if !problemRows.isEmpty {
                Button {
                    isShowingProblems = true
                } label: {
                    HStack(spacing: Theme.spacing4) {
                        Text(problemTitle)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                    }
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textSecondary)
                }
                .buttonStyle(.plain)
                .disabled(isBusy)
                .help("查看每项的完整原因")
            }

            if let report, report.canRollback {
                Button("撤销本次清理") {
                    onRollback()
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(isBusy)
                .help(isBusy ? "正在处理，请稍候" : "按清理日志逆序把文件放回原路径")
            }

            Button("打开废纸篓") {
                onOpenTrash()
            }
            .buttonStyle(CapsuleSecondaryButtonStyle())
            .disabled(isBusy)

            closeButton
        }
    }

    /// 「查看 N 项未移出 / 未恢复」。
    private var problemTitle: String {
        if rollback != nil {
            return "查看 \(problemRows.count) 项未恢复"
        }
        return "查看 \(problemRows.count) 项未移出"
    }

    private var problemRows: [ApplyProblemRow] {
        if let rollback {
            return ApplyProblemRow.rows(for: rollback)
        }
        guard let report else { return [] }
        return ApplyProblemRow.rows(for: report)
    }
}
