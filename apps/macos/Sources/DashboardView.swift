import AppKit
import Combine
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
            model.startLiveUpdates()
            // 冒烟/截图用：RINSE_AUTOSCAN=1 时启动即扫描一次。
            if ProcessInfo.processInfo.environment["RINSE_AUTOSCAN"] == "1" {
                model.scan()
            }
        }
        // 只有「窗口完全不可见」才停表；失焦、被别的窗口部分遮挡都不算。
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didChangeOcclusionStateNotification)) { note in
            guard let window = note.object as? NSWindow else { return }
            model.setWindowVisible(window.occlusionState.contains(.visible))
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.willSleepNotification)) { _ in
            model.suspendLiveUpdates()
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)) { _ in
            model.resumeLiveUpdates()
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
                ReadoutRow(label: "CPU", value: cpuValue, sub: cpuDetail)
                rule
                ReadoutRow(
                    label: "磁盘可用",
                    value: model.status.map { Format.bytes($0.disk.importantAvailableBytes) } ?? "—",
                    sub: model.status.map { diskDetail($0.disk) } ?? "读取中"
                )
                rule
                ReadoutRow(
                    label: "内存已用",
                    value: model.status.map { Format.percent1($0.memory.usedPercent) } ?? "—",
                    sub: model.status.map { "压力：\($0.memory.pressure.label)" } ?? "读取中"
                )
                rule
                ReadoutRow(
                    label: "Swap",
                    value: model.status.map { Format.bytes($0.memory.swapUsedBytes) } ?? "—",
                    sub: swapDetail,
                    info: Self.swapExplanation
                )
                .help(Self.swapHint)
            }
        }
    }

    /// CPU 使用率：显示最近 3 次采样的平均；没有样本时显示「—」，绝不显示 0%。
    private var cpuValue: String {
        guard let cpu = model.cpu else { return "—" }
        return Format.percent1(cpu.usagePercent)
    }

    /// 明细行：平均值覆盖的秒数 + 三分量（nice 并入用户）。
    /// CPU 是中性文字，强调色仍只留给主操作与 hero 数字。
    private var cpuDetail: String {
        guard let cpu = model.cpu else {
            return model.status == nil ? "读取中" : "等待采样"
        }
        return String(
            format: "近 %d 秒 · 系统 %.1f · 用户 %.1f · 空闲 %.1f",
            max(1, model.cpuWindowSeconds),
            cpu.systemPercent,
            cpu.displayUserPercent,
            cpu.idlePercent
        )
    }

    /// 可用量是「含可清除」口径，把其中可清除的部分单列，避免把可清除当成马上能删的字节。
    private func diskDetail(_ disk: DiskStat) -> String {
        "可用率 \(Format.percent1(disk.availablePercent)) · 其中可清除 \(Format.bytes(disk.purgeableBytes))"
    }

    /// swap 只报字节：总量是动态增长的，拿它做分母的百分比没有可比性。
    private var swapDetail: String {
        guard let memory = model.status?.memory else { return "读取中" }
        return "已分配 \(Format.bytes(memory.swapTotalBytes))"
    }

    /// Swap 行 ⓘ 的全文；`.help` 用同一段话的短版。
    private static let swapExplanation = """
    Swap（交换内存）是磁盘上的备用内存：物理内存不够时，系统把不常用的内存页换到这里。\
    macOS 的 swap 总量会按需增长，所以这里报字节而不报百分比。\
    占用高通常说明内存吃紧，但清理工具无法直接「清 swap」。
    """
    private static let swapHint = "Swap 是磁盘上的备用内存，物理内存不够时启用；总量按需增长，清理工具无法直接释放。"

    private var rule: some View {
        Rectangle()
            .fill(Theme.border)
            .frame(height: 1)
    }
}

/// 一行读数：左侧标签（可选 ⓘ 说明按钮），右侧数值 + 明细。
/// 独立成 View 是为了让 ⓘ 的 popover 状态有地方放——函数里声明不了 `@State`。
private struct ReadoutRow: View {
    let label: String
    let value: String
    let sub: String
    /// 非空时在标签旁显示 ⓘ，点开 popover 显示这段说明。
    var info: String?

    @State private var showsInfo = false

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            HStack(spacing: Theme.space1) {
                Text(label)
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textSecondary)
                if let info {
                    Button {
                        showsInfo.toggle()
                    } label: {
                        Image(systemName: "info.circle")
                            .font(.system(size: 11, weight: .regular))
                            .foregroundStyle(Theme.textTertiary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(label) 说明")
                    .popover(isPresented: $showsInfo) {
                        Text(info)
                            .font(Theme.fontCaption)
                            .foregroundStyle(Theme.textPrimary)
                            .lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(width: 300, alignment: .leading)
                            .padding(Theme.space4)
                    }
                }
            }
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