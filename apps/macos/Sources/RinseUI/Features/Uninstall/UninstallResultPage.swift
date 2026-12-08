import AppKit
import RinseContract
import SwiftUI

/// 卸载结果页：已移入废纸篓 / 跳过 / 失败三段，与回滚结果和诚实提示。
struct UninstallResultPage: View {
    let report: UninstallApplyReport
    let rollback: UninstallRollbackReport?
    let isBusy: Bool
    let onRollback: () -> Void
    let onBack: () -> Void

    @Environment(\.colorSchemeContrast) private var contrast
    @State private var showsProblems = false
    private static let expandedLimit = 40

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.spacing20) {
                hero
                if let rollback {
                    rollbackSummary(rollback)
                } else {
                    applySummary
                }
                problemSections
                if let rollback, !rollback.notes.isEmpty {
                    notes(rollback.notes)
                }
                actions
            }
            .padding(Theme.spacing24)
            .frame(maxWidth: Theme.pageMaxWidth, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .top)
        }
        .scrollIndicators(.never)
    }

    private var hero: some View {
        HStack(spacing: Theme.spacing12) {
            Image(systemName: rollback == nil ? "checkmark.circle.fill" : "arrow.uturn.backward.circle.fill")
                .font(Theme.fontMessageIcon)
                .foregroundStyle(rollback == nil ? Theme.safe : Theme.accent)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Theme.spacing4) {
                Text(rollback == nil ? "卸载完成" : "卸载已撤销")
                    .font(Theme.fontTitle)
                    .foregroundStyle(Theme.textPrimary)
                Text(
                    rollback == nil
                        ? "文件已经移入系统废纸篓，可随时找回。"
                        : "已按 journal 逆序把可恢复的文件放回原路径。"
                )
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textSecondary)
            }
        }
    }

    private var applySummary: some View {
        HStack(spacing: Theme.spacing12) {
            countCard(value: report.trashedCount, unit: "项", title: "已移入废纸篓", color: Theme.safe)
            countCard(value: report.skippedCount, unit: "项", title: "跳过", color: Theme.caution)
            countCard(value: report.failedCount, unit: "项", title: "失败", color: Theme.danger)
        }
    }

    private func rollbackSummary(_ report: UninstallRollbackReport) -> some View {
        HStack(spacing: Theme.spacing12) {
            countCard(value: report.restoredCount, unit: "项", title: "已放回", color: Theme.safe)
            countCard(value: report.skippedCount, unit: "项", title: "跳过", color: Theme.caution)
            countCard(value: report.failedCount, unit: "项", title: "失败", color: Theme.danger)
        }
    }

    private func countCard(value: UInt64, unit: String, title: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: Theme.spacing4) {
            Text("\(value) \(unit)")
                .font(Theme.fontMetric)
                .foregroundStyle(color)
                .monospacedDigit()
            Text(title)
                .font(Theme.fontMicro)
                .foregroundStyle(Theme.textTertiary(for: contrast))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.spacing12)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radiusSurface, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Theme.radiusSurface, style: .continuous)
                .strokeBorder(Theme.cardBorder(for: contrast, isHovered: false), lineWidth: Theme.hairlineWidth)
        }
    }

    private struct Problem: Identifiable {
        let id: String
        let path: String
        let reason: String?
        let isFailed: Bool
    }

    private var problems: [Problem] {
        if let rollback {
            return rollback.outcomes
                .filter { $0.status != .restored }
                .map {
                    Problem(
                        id: $0.findingID,
                        path: $0.path,
                        reason: $0.reason,
                        isFailed: $0.status == .failed
                    )
                }
        }
        return report.outcomes
            .filter { $0.status != .trashed }
            .map {
                Problem(
                    id: $0.findingID,
                    path: $0.path,
                    reason: $0.reason,
                    isFailed: $0.status == .failed
                )
            }
    }

    @ViewBuilder private var problemSections: some View {
        if !problems.isEmpty {
            DisclosureGroup(isExpanded: $showsProblems) {
                VStack(alignment: .leading, spacing: Theme.spacing8) {
                    ForEach(problems.prefix(Self.expandedLimit)) { problem in
                        problemRow(problem)
                    }
                    if problems.count > Self.expandedLimit {
                        Text("还有 \(problems.count - Self.expandedLimit) 项，完整记录见 journal。")
                            .font(Theme.fontMicro)
                            .foregroundStyle(Theme.textTertiary(for: contrast))
                    }
                }
                .padding(.top, Theme.spacing8)
            } label: {
                Text("未完成的条目（\(problems.count)）")
                    .font(Theme.fontCardTitle)
                    .foregroundStyle(Theme.textPrimary)
            }
        }
    }

    private func problemRow(_ problem: Problem) -> some View {
        HStack(alignment: .top, spacing: Theme.spacing8) {
            Image(systemName: problem.isFailed ? "xmark.circle" : "minus.circle")
                .font(Theme.fontInlineIcon)
                .foregroundStyle(problem.isFailed ? Theme.danger : Theme.caution)
            VStack(alignment: .leading, spacing: Theme.spacing2) {
                Text(problem.path)
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let reason = problem.reason {
                    Text(reason)
                        .font(Theme.fontMicro)
                        .foregroundStyle(Theme.textTertiary(for: contrast))
                }
            }
        }
        .padding(Theme.spacing8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surfaceSubtle, in: RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous))
    }

    private func notes(_ notes: [String]) -> some View {
        VStack(alignment: .leading, spacing: Theme.spacing4) {
            ForEach(notes, id: \.self) { note in
                Text(note)
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .padding(Theme.spacing12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.accentSubtle, in: RoundedRectangle(cornerRadius: Theme.radiusSurface, style: .continuous))
    }

    private var actions: some View {
        HStack(spacing: Theme.spacing12) {
            if rollback == nil {
                Button("撤销本次卸载") { onRollback() }
                    .buttonStyle(CapsuleSecondaryButtonStyle())
                    .disabled(isBusy || report.trashedCount == 0)
            }
            Button("打开废纸篓") {
                NSWorkspace.shared.open(
                    URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".Trash")
                )
            }
            .buttonStyle(GhostButtonStyle())
            Spacer()
            Button("返回应用列表") { onBack() }
                .buttonStyle(PrimaryButtonStyle(isCapsule: true))
        }
        .padding(.top, Theme.spacing8)
    }
}
