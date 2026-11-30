import RinseContract
import SwiftUI

/// 控制条：档位选择、当前档位的一句说明、上次扫描的摘要、「开始扫描」。
struct ControlBar: View {
    @Bindable var model: AppModel

    private var isScanning: Bool { model.scanPhase == .scanning }

    var body: some View {
        HStack(spacing: Theme.spacing12) {
            PanelSelector(selection: $model.panel)
            Text(model.panel.hint)
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textTertiary)
                .lineLimit(1)
            Spacer(minLength: Theme.spacing16)
            if let stats = model.lastScan?.plan.scan {
                Text(stats.caption)
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textTertiary)
                    .monospacedDigit()
            }
            scanButton
        }
    }

    private var scanButton: some View {
        Button {
            Task { await model.scan() }
        } label: {
            HStack(spacing: Theme.spacing8) {
                if isScanning {
                    ProgressView()
                        .controlSize(.small)
                        .tint(Theme.background)
                }
                Text(isScanning ? "扫描中…" : "开始扫描")
            }
        }
        .buttonStyle(PrimaryButtonStyle())
        .disabled(isScanning)
        .keyboardShortcut("r", modifiers: [.command])
    }
}

/// 档位的分段选择器。
private struct PanelSelector: View {
    /// 相邻两段之间那根竖线的高度：比文字略高，不顶到上下边。
    private static let separatorHeight: CGFloat = 18

    @Binding var selection: PanelChoice

    var body: some View {
        HStack(spacing: 0) {
            ForEach(PanelChoice.allCases, id: \.self) { panel in
                if panel != PanelChoice.allCases.first {
                    Hairline(axis: .vertical).frame(height: Self.separatorHeight)
                }
                segment(for: panel)
            }
        }
        .surfaceChrome()
    }

    private func segment(for panel: PanelChoice) -> some View {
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
        .accessibilityLabel("档位：\(panel.title)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
