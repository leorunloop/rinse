import SwiftUI

// MARK: - 结果区（含空 / 加载 / 错误状态）

struct ResultsPanel: View {
    @ObservedObject var model: AppModel

    var body: some View {
        PanelSurface(raised: true) {
            VStack(alignment: .leading, spacing: Theme.space3) {
                header
                content
            }
        }
        .frame(maxHeight: .infinity)
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.space2) {
            Text("候选项")
                .font(Theme.fontTitle)
                .foregroundStyle(Theme.textPrimary)
            Text(countLabel)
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

    private var countLabel: String {
        guard let plan = model.plan else { return "尚未扫描" }
        return "\(plan.findings.count) 个"
    }

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .scanning:
            centered {
                ProgressView()
                    .controlSize(.large)
                    .tint(Theme.accent)
                Text("正在扫描…")
                    .font(Theme.fontBody)
                    .foregroundStyle(Theme.textSecondary)
                Text("要遍历约一百万个文件，通常 5–10 秒。窗口不会卡住。")
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textTertiary)
            }
        case .failed(let message):
            centered {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 22, weight: .regular))
                    .foregroundStyle(Theme.caution)
                Text("扫描失败")
                    .font(Theme.fontBody)
                    .foregroundStyle(Theme.textPrimary)
                Text(message)
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textTertiary)
                    .multilineTextAlignment(.center)
                Button("重试") { model.scan() }
                    .buttonStyle(GhostButtonStyle())
                    .padding(.top, Theme.space2)
            }
        case .idle:
            centered {
                Image(systemName: "drop")
                    .font(.system(size: 22, weight: .regular))
                    .foregroundStyle(Theme.textTertiary)
                Text("还没有扫描结果")
                    .font(Theme.fontBody)
                    .foregroundStyle(Theme.textPrimary)
                Text("选一个面板，点「开始扫描」。M1 只扫描与预览，不会删除任何文件。")
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textTertiary)
            }
        case .done:
            if let plan = model.plan, plan.findings.isEmpty {
                centered {
                    Image(systemName: "checkmark.circle")
                        .font(.system(size: 22, weight: .regular))
                        .foregroundStyle(Theme.accent)
                    Text("这个面板下没有可回收项")
                        .font(Theme.fontBody)
                        .foregroundStyle(Theme.textPrimary)
                    Text("试试「标准洗」或「强力洗」，它们允许更大的范围。")
                        .font(Theme.fontCaption)
                        .foregroundStyle(Theme.textTertiary)
                }
            } else if let plan = model.plan {
                columnHeader
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(plan.findings) { finding in
                            FindingRow(
                                finding: finding,
                                selected: model.selectedIDs.contains(finding.id)
                            )
                        }
                    }
                }
                .frame(maxHeight: .infinity)
                .scrollIndicators(.visible)
                footer(plan)
            }
        }
    }

    private var columnHeader: some View {
        HStack(spacing: Theme.space3) {
            Text("大小")
                .frame(width: 104, alignment: .trailing)
            Text("路径")
            Spacer(minLength: Theme.space2)
            Text("类型")
                .frame(width: 56, alignment: .leading)
            Text("风险")
                .frame(width: 44, alignment: .center)
            Text("最近变动")
                .frame(width: 64, alignment: .trailing)
        }
        .font(Theme.fontCaption)
        .foregroundStyle(Theme.textTertiary)
        .padding(.bottom, Theme.space1)
    }

    private func footer(_ plan: ScanPlan) -> some View {
        HStack(spacing: Theme.space2) {
            Circle()
                .fill(Theme.accent)
                .frame(width: 5, height: 5)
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
        .padding(.top, Theme.space2)
    }

    private func centered<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: Theme.space2) {
            content()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - 单行

struct FindingRow: View {
    let finding: Finding
    let selected: Bool

    var body: some View {
        HStack(spacing: Theme.space3) {
            HStack(spacing: Theme.space2) {
                Circle()
                    .fill(selected ? Theme.accent : Color.clear)
                    .frame(width: 5, height: 5)
                Text(Format.bytes(finding.bytes))
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(width: 92, alignment: .trailing)
            }
            .frame(width: 104, alignment: .trailing)

            Text(shortPath)
                .font(Theme.fontBody)
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(finding.path)

            Spacer(minLength: Theme.space2)

            Text(kindLabel)
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textTertiary)
                .frame(width: 56, alignment: .leading)
            RiskChip(risk: finding.risk)
            Text(Format.age(days: finding.ageDays))
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 64, alignment: .trailing)
        }
        .padding(.vertical, Theme.space2)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Theme.border.opacity(0.55))
                .frame(height: 1)
        }
    }

    /// 省略 home 前缀，只显示有信息量的部分（完整路径在 tooltip 里）。
    private var shortPath: String {
        let home = NSHomeDirectory()
        if finding.path.hasPrefix(home + "/") {
            return String(finding.path.dropFirst(home.count + 1))
                .replacingOccurrences(of: "Library/", with: "")
        }
        return finding.path
    }

    private var kindLabel: String {
        switch finding.kind {
        case "cache": return "缓存"
        case "log": return "日志"
        case "saved_state": return "窗口状态"
        case "derived_data": return "构建缓存"
        case "archive": return "归档"
        case "device_support": return "设备支持"
        case "trash": return "废纸篓"
        case "large_file": return "大文件"
        case "uninstall_residue": return "卸载残留"
        default: return finding.kind
        }
    }
}