import SwiftUI

/// 结果区：候选项表格，以及没有表格可看时的四种说明（未扫描、扫描中、失败、无候选）。
struct ResultsPanel: View {
    @ObservedObject var model: AppModel

    private static let messageIconFont = Font.system(size: 22)

    var body: some View {
        PanelSurface(isRaised: true) {
            VStack(alignment: .leading, spacing: Theme.spacing12) {
                header
                content
            }
        }
        .frame(maxHeight: .infinity)
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.spacing8) {
            Text("候选项")
                .font(Theme.fontTitle)
                .foregroundStyle(Theme.textPrimary)
            Text(model.plan.map { "\($0.findings.count) 个" } ?? "尚未扫描")
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textTertiary)
            Spacer()
            if let plan = model.plan, !plan.skipped.isEmpty {
                Text("跳过 \(plan.skipped.count) 项")
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textTertiary)
            }
        }
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .idle:
            CenteredMessage(
                title: "还没有扫描结果",
                detail: "选一个面板，点「开始扫描」。M1 只扫描与预览，不会删除任何文件。"
            ) {
                messageIcon("drop", tint: Theme.textTertiary)
            }
        case .scanning:
            CenteredMessage(
                title: "正在扫描…",
                detail: "要遍历约一百万个文件，通常 5–10 秒。窗口不会卡住。"
            ) {
                ProgressView()
                    .controlSize(.large)
                    .tint(Theme.accent)
            }
        case .failed(let message):
            CenteredMessage(title: "扫描失败", detail: message) {
                messageIcon("exclamationmark.triangle", tint: Theme.caution)
            } accessory: {
                Button("重试") { model.scan() }
                    .buttonStyle(GhostButtonStyle())
                    .padding(.top, Theme.spacing8)
            }
        case .done:
            if let plan = model.plan, !plan.findings.isEmpty {
                findingsTable(plan)
            } else {
                CenteredMessage(
                    title: "这个面板下没有可回收项",
                    detail: "试试「标准洗」或「强力洗」，它们允许更大的范围。"
                ) {
                    messageIcon("checkmark.circle", tint: Theme.accent)
                }
            }
        }
    }

    private func messageIcon(_ systemName: String, tint: Color) -> some View {
        Image(systemName: systemName)
            .font(Self.messageIconFont)
            .foregroundStyle(tint)
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private func findingsTable(_ plan: ScanPlan) -> some View {
        let selectedIDs = model.selectedFindingIDs
        columnHeader
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(plan.findings) { finding in
                    FindingRow(finding: finding, isSelected: selectedIDs.contains(finding.id))
                }
            }
        }
        .frame(maxHeight: .infinity)
        .scrollIndicators(.visible)
        footer(plan)
    }

    private var columnHeader: some View {
        HStack(spacing: Theme.spacing12) {
            Text("大小")
                .frame(width: FindingColumn.size, alignment: .trailing)
            Text("路径")
            Spacer(minLength: Theme.spacing8)
            Text("类型")
                .frame(width: FindingColumn.kind, alignment: .leading)
            Text("风险")
                .frame(width: FindingColumn.risk, alignment: .center)
            Text("最近变动")
                .frame(width: FindingColumn.age, alignment: .trailing)
        }
        .font(Theme.fontCaption)
        .foregroundStyle(Theme.textTertiary)
        .padding(.bottom, Theme.spacing4)
    }

    private func footer(_ plan: ScanPlan) -> some View {
        HStack(spacing: Theme.spacing8) {
            StatusDot(color: Theme.accent)
            Text("入选 \(plan.selected.count) 项")
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textSecondary)
            Text("·")
                .foregroundStyle(Theme.textTertiary)
            Text("M1 只读：只扫描与预览，不会删除任何文件")
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textTertiary)
            Spacer()
        }
        .padding(.top, Theme.spacing8)
    }
}
