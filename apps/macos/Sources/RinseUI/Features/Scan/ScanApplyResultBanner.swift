import RinseContract
import SwiftUI

/// 清理完成后的结果条：诚实三分类 + 撤销 + 打开废纸篓 + 失败明细。
///
/// 措辞上有一条硬规矩：**绝不说「已释放 X GB 磁盘空间」**。
/// 文件只是移进了废纸篓，磁盘空间要等用户清空废纸篓才真正释放。
struct ScanApplyResultBanner: View {
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
    let onRescan: () -> Void
    let onDismiss: () -> Void

    /// 有未移出项时默认展开明细：用户点完清理最想知道的就是「为什么没清掉」，
    /// 让他再点一次才看到原因，等于把答案藏起来。
    @State private var showsProblems: Bool

    init(
        report: ApplyReport?,
        rollback: RollbackReport?,
        failure: String?,
        isBusy: Bool,
        onRollback: @escaping () -> Void,
        onOpenTrash: @escaping () -> Void,
        onRescan: @escaping () -> Void,
        onDismiss: @escaping () -> Void
    ) {
        self.report = report
        self.rollback = rollback
        self.failure = failure
        self.isBusy = isBusy
        self.onRollback = onRollback
        self.onOpenTrash = onOpenTrash
        self.onRescan = onRescan
        self.onDismiss = onDismiss
        let problems = (report?.skippedCount ?? 0) + (report?.failedCount ?? 0)
        let rollbackProblems = (rollback?.skippedCount ?? 0) + (rollback?.failedCount ?? 0)
        self._showsProblems = State(initialValue: problems + rollbackProblems > 0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            content
                .padding(.horizontal, Theme.spacing16)
                .padding(.vertical, Theme.spacing12)

            if showsProblems, !problemRows.isEmpty {
                Hairline(color: Theme.borderSubtle)

                problemList
                    .padding(.horizontal, Theme.spacing16)
                    .padding(.vertical, Theme.spacing12)
            }
        }
        .background(Theme.surfaceSubtle)
        .clipShape(RoundedRectangle(cornerRadius: Theme.radiusSurface, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.radiusSurface, style: .continuous)
                .strokeBorder(Theme.cardBorder(for: contrast, isHovered: false), lineWidth: Theme.hairlineWidth)
        )
        .animation(reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration), value: showsProblems)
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

            if !problemRows.isEmpty {
                Button(showsProblems ? "收起明细" : "查看 \(problemRows.count) 项未移出") {
                    showsProblems.toggle()
                }
                .buttonStyle(.plain)
                .font(Theme.fontMicro)
                .foregroundStyle(Theme.textSecondary)
            }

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

    /// 归类后的跳过原因，供摘要与详情共用。
    ///
    /// 只有清理结果会用到它：撤销态的标题与补充说明都改由 `rollback` 自成一套文案。
    private var skipDigest: [ApplySkipDigest.Category] {
        ApplySkipDigest.digest(of: report?.outcomes ?? [])
    }

    /// 补充说明：跳过/失败的数量与原因概览。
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

        // 把内核的逐条原因聚合成一句能照着做的话。
        let digest = skipDigest
        guard let first = digest.first else {
            return "其中 \(problems) 项未移出，展开明细可以看到具体原因"
        }
        if first.affected.isEmpty {
            return first.advice
        }
        return "涉及：\(first.affected.joined(separator: "、"))。\(first.advice)"
    }

    private var actions: some View {
        HStack(spacing: Theme.spacing8) {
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

            Button("重新扫描") {
                onRescan()
            }
            .buttonStyle(CapsuleSecondaryButtonStyle())
            .disabled(isBusy)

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
    }

    /// 未移出/未恢复的条目及其原因，逐条列出。
    private var problemRows: [(path: String, reason: String)] {
        if let rollback {
            return rollback.problemOutcomes.map { ($0.path, $0.reason ?? "未能恢复") }
        }
        guard let report else { return [] }
        return report.problemOutcomes.map { ($0.path, $0.reason ?? "未移出") }
    }

    private var problemList: some View {
        VStack(alignment: .leading, spacing: Theme.spacing6) {
            ForEach(Array(problemRows.enumerated()), id: \.offset) { _, row in
                HStack(alignment: .top, spacing: Theme.spacing8) {
                    Text(row.path)
                        .font(Theme.fontCaptionMono)
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Spacer(minLength: Theme.spacing8)

                    Text(row.reason)
                        .font(Theme.fontMicro)
                        .foregroundStyle(Theme.textTertiary(for: contrast))
                        .lineLimit(1)
                }
            }
        }
    }
}
