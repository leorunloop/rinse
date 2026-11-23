import SwiftUI

/// 控制条：面板选择、当前面板的一句说明、上次扫描的摘要、「开始扫描」。
struct ControlBar: View {
    @ObservedObject var model: AppModel

    var body: some View {
        HStack(spacing: Theme.spacing12) {
            PanelSelector(selection: $model.panel)
            Text(model.panel.hint)
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textTertiary)
                .lineLimit(1)
            Spacer(minLength: Theme.spacing16)
            if let scan = model.plan?.scan {
                Text(summary(of: scan))
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textTertiary)
                    .monospacedDigit()
            }
            scanButton
        }
    }

    /// 例如「fast · 1,051,788 文件 · 7.8 秒」。
    private func summary(of scan: ScanStats) -> String {
        let seconds = String(format: "%.1f", Double(scan.elapsedMs) / 1000)
        return "\(scan.walker) · \(DisplayFormat.groupedCount(scan.files)) 文件 · \(seconds) 秒"
    }

    private var scanButton: some View {
        Button {
            model.scan()
        } label: {
            HStack(spacing: Theme.spacing8) {
                if model.isScanning {
                    ProgressView()
                        .controlSize(.small)
                        .tint(Theme.background)
                }
                Text(model.isScanning ? "扫描中…" : "开始扫描")
            }
        }
        .buttonStyle(PrimaryButtonStyle())
        .disabled(model.isScanning)
        .keyboardShortcut("r", modifiers: [.command])
    }
}

/// 面板的分段选择器。
private struct PanelSelector: View {
    @Binding var selection: RinsePanel

    var body: some View {
        HStack(spacing: 0) {
            ForEach(RinsePanel.allCases) { panel in
                if panel != RinsePanel.allCases.first {
                    Hairline(axis: .vertical).frame(height: 18)
                }
                segment(for: panel)
            }
        }
        .surfaceChrome()
    }

    private func segment(for panel: RinsePanel) -> some View {
        let isSelected = selection == panel
        return Button {
            selection = panel
        } label: {
            Text(panel.title)
                .font(Theme.fontCaption)
                .foregroundStyle(isSelected ? Theme.accent : Theme.textSecondary)
                .padding(.horizontal, Theme.spacing12)
                .padding(.vertical, Theme.spacing8)
                .background(isSelected ? Theme.accentSubtle : Color.clear)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(panel.hint)
        .accessibilityLabel("面板：\(panel.title)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
