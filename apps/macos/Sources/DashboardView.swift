import SwiftUI

// MARK: - 顶层布局

struct RootView: View {
    @StateObject private var model = AppModel()

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space6) {
            HeaderBar(model: model)
            MetricsRow(model: model)
            ControlBar(model: model)
            ResultsPanel(model: model)
        }
        .padding(Theme.space8)
        .frame(minWidth: 960, minHeight: 680)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.bg)
        .preferredColorScheme(.dark)
        .onAppear {
            model.refreshStatus()
            // 冒烟/截图用：RINSE_AUTOSCAN=1 时启动即扫描一次。
            if ProcessInfo.processInfo.environment["RINSE_AUTOSCAN"] == "1" {
                model.scan()
            }
        }
    }
}

// MARK: - 顶栏

struct HeaderBar: View {
    @ObservedObject var model: AppModel

    var body: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: Theme.space1) {
                Text("RINSE")
                    .font(.system(size: 19, weight: .semibold))
                    .tracking(3)
                    .foregroundStyle(Theme.textPrimary)
                Text("Mac 清理与冲净 · M1 只读扫描")
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textTertiary)
            }
            Spacer()
            fdaBadge
            Button("重新读取") { model.refreshStatus() }
                .buttonStyle(GhostButtonStyle())
        }
    }

    private var fdaBadge: some View {
        HStack(spacing: Theme.space2) {
            Circle()
                .fill(fdaTint)
                .frame(width: 6, height: 6)
            Text(fdaText)
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textSecondary)
        }
        .padding(.horizontal, Theme.space3)
        .padding(.vertical, Theme.space2)
        .background(Theme.surface)
        .clipShape(Capsule())
        .overlay(Capsule().strokeBorder(Theme.border, lineWidth: 1))
    }

    private var fdaText: String {
        switch model.status?.fullDiskAccess {
        case "granted": return "完全磁盘访问：已开启"
        case "denied": return "完全磁盘访问：未开启"
        default: return model.statusError == nil ? "完全磁盘访问：读取中" : "完全磁盘访问：未知"
        }
    }

    private var fdaTint: Color {
        switch model.status?.fullDiskAccess {
        case "granted": return Theme.accent
        case "denied": return Theme.caution
        default: return Theme.textTertiary
        }
    }
}

// MARK: - 指标区

struct MetricsRow: View {
    @ObservedObject var model: AppModel

    var body: some View {
        HStack(alignment: .top, spacing: Theme.space4) {
            heroCard.frame(maxWidth: .infinity, alignment: .leading)
            readouts.frame(width: 320)
        }
    }

    private var heroCard: some View {
        PanelSurface {
            VStack(alignment: .leading, spacing: Theme.space2) {
                MicroLabel(text: "可回收空间")
                Text(heroValue)
                    .font(Theme.fontHero)
                    .monospacedDigit()
                    .foregroundStyle(Theme.accent)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(heroSubtitle)
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textTertiary)
                if let reason = model.dispatchReasons.first {
                    Text(reason)
                        .font(Theme.fontBody)
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, Theme.space1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var heroValue: String {
        guard let plan = model.plan else { return "—" }
        return Format.bytes(plan.reclaimableBytes)
    }

    private var heroSubtitle: String {
        guard let plan = model.plan else {
            return "点「开始扫描」看看这台 Mac 能清出多少空间"
        }
        let selected = plan.selected.count
        if plan.scan.partial || plan.scan.unreadableDirs > 0 {
            return "至少约 · 入选 \(selected) 项 · \(plan.scan.unreadableDirs) 个目录不可读"
        }
        return "入选 \(selected) 项 · 共 \(plan.findings.count) 个候选项"
    }

    private var readouts: some View {
        PanelSurface {
            VStack(spacing: Theme.space3) {
                readout(
                    label: "磁盘可用",
                    value: model.status.map { Format.bytes($0.disk.freeBytes) } ?? "—",
                    sub: model.status.map { "\(Format.percent($0.disk.freePercent)) 空闲" } ?? "读取中"
                )
                rule
                readout(
                    label: "内存空闲",
                    value: model.status.map { Format.percent($0.memory.freePercent) } ?? "—",
                    sub: model.status.map { "压力：\(pressureLabel($0.memory.pressure))" } ?? "读取中"
                )
                rule
                readout(
                    label: "Swap",
                    value: model.status.map { Format.percent($0.memory.swapUsedPercent) } ?? "—",
                    sub: swapDetail
                )
            }
        }
    }

    private var swapDetail: String {
        guard let memory = model.status?.memory else { return "读取中" }
        return "\(Format.bytes(memory.swapUsedBytes)) / \(Format.bytes(memory.swapTotalBytes))"
    }

    private func readout(label: String, value: String, sub: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textSecondary)
            Spacer(minLength: Theme.space2)
            VStack(alignment: .trailing, spacing: 2) {
                Text(value)
                    .font(.system(size: 15, weight: .medium, design: .monospaced))
                    .foregroundStyle(Theme.textPrimary)
                Text(sub)
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textTertiary)
            }
        }
    }

    private var rule: some View {
        Rectangle()
            .fill(Theme.border)
            .frame(height: 1)
    }

    private func pressureLabel(_ raw: String) -> String {
        switch raw {
        case "normal": return "正常"
        case "warning": return "紧张"
        case "critical": return "紧张"
        case "unknown": return "未知"
        default: return raw
        }
    }
}

// MARK: - 控制条

struct ControlBar: View {
    @ObservedObject var model: AppModel

    var body: some View {
        HStack(spacing: Theme.space3) {
            PanelSelector(selection: $model.panel)
            Text(model.panel.hint)
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textTertiary)
                .lineLimit(1)
            Spacer(minLength: Theme.space4)
            if let summary = model.scanSummary {
                Text(summary)
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textTertiary)
                    .monospacedDigit()
            }
            scanButton
        }
    }

    private var scanButton: some View {
        Button {
            model.scan()
        } label: {
            HStack(spacing: Theme.space2) {
                if model.isScanning {
                    ProgressView()
                        .controlSize(.small)
                        .tint(Theme.bg)
                }
                Text(model.isScanning ? "扫描中…" : "开始扫描")
            }
        }
        .buttonStyle(PrimaryButtonStyle())
        .disabled(model.isScanning)
        .keyboardShortcut("r", modifiers: [.command])
    }
}

struct PanelSelector: View {
    @Binding var selection: RinsePanel

    var body: some View {
        HStack(spacing: 0) {
            ForEach(RinsePanel.allCases) { panel in
                Button {
                    selection = panel
                } label: {
                    Text(panel.title)
                        .font(Theme.fontCaption)
                        .foregroundStyle(selection == panel ? Theme.accent : Theme.textSecondary)
                        .padding(.horizontal, Theme.space3)
                        .padding(.vertical, Theme.space2)
                        .background(selection == panel ? Theme.accentSubtle : Color.clear)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(panel.hint)
                .accessibilityLabel("面板：\(panel.title)")

                if panel != RinsePanel.allCases.last {
                    Rectangle()
                        .fill(Theme.border)
                        .frame(width: 1, height: 18)
                }
            }
        }
        .background(Theme.surface)
        .clipShape(RoundedRectangle(cornerRadius: Theme.radiusSurface, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.radiusSurface, style: .continuous)
                .strokeBorder(Theme.border, lineWidth: 1)
        )
    }
}

// MARK: - 按钮样式

struct PrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Theme.bg)
            .padding(.horizontal, Theme.space4)
            .padding(.vertical, Theme.space2)
            .background(Theme.accent.opacity(configuration.isPressed ? 0.75 : 1))
            .clipShape(RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous))
    }
}

struct GhostButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Theme.textSecondary)
            .padding(.horizontal, Theme.space3)
            .padding(.vertical, Theme.space2)
            .background(Theme.surface.opacity(configuration.isPressed ? 1 : 0))
            .clipShape(RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous)
                    .strokeBorder(Theme.border, lineWidth: 1)
            )
    }
}