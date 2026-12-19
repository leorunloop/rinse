import RinseContract
import SwiftUI

/// 下段无框宽幅双栏进程榜单：左列 CPU 占用最高 Top 4，中间发丝竖线，右列常驻内存最高 Top 4。
struct OverviewProcessesBand: View {
    @ObserveInjection private var inject

    let model: AppModel

    var body: some View {
        HStack(alignment: .top, spacing: Theme.spacing24) {
            ProcessColumn(
                title: "CPU 占用最高",
                subtitle: "按整机容量占比",
                entries: model.topCpuProcesses,
                mode: .cpu,
                emptyMessage: model.statusError == nil ? "等待两次采样求差…" : "读取失败",
                hasError: model.statusError != nil
            )
            .frame(maxWidth: .infinity, alignment: .topLeading)

            Hairline(axis: .vertical, color: Theme.borderSubtle)

            ProcessColumn(
                title: "内存占用最高",
                subtitle: "物理常驻内存",
                entries: model.topMemoryProcesses,
                mode: .memory(totalBytes: model.memory?.totalBytes ?? 0),
                emptyMessage: model.statusError == nil ? "读取进程中…" : "读取失败",
                hasError: model.statusError != nil
            )
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .fixedSize(horizontal: false, vertical: true)
        .enableInjection()
    }
}

private struct ProcessColumn: View {
    enum Mode {
        case cpu
        case memory(totalBytes: UInt64)
    }

    private static let rowHeight: CGFloat = 28

    @Environment(\.colorSchemeContrast) private var contrast
    @State private var hoveredEntryID: Int32?
    @ObserveInjection private var inject

    let title: String
    let subtitle: String
    let entries: [ProcessEntry]
    let mode: Mode
    let emptyMessage: String
    let hasError: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spacing8) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                Spacer(minLength: Theme.spacing8)
                Text(subtitle)
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
            }
            .padding(.horizontal, Theme.spacing8)

            if entries.isEmpty {
                Text(emptyMessage)
                    .font(Theme.fontCaption)
                    .foregroundStyle(hasError ? Theme.danger : Theme.textTertiary(for: contrast))
                    .padding(.horizontal, Theme.spacing8)
                    .frame(maxWidth: .infinity, minHeight: Self.rowHeight * 3, alignment: .leading)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                        ProcessRowView(
                            rank: index + 1,
                            entry: entry,
                            ratio: barRatio(for: entry),
                            barFill: barFill,
                            valueText: primaryValue(for: entry),
                            tooltip: rowTooltip(entry),
                            isHovered: hoveredEntryID == entry.id,
                            onHoverChanged: { hovering in
                                if hovering {
                                    hoveredEntryID = entry.id
                                } else if hoveredEntryID == entry.id {
                                    hoveredEntryID = nil
                                }
                            }
                        )
                    }
                }
                .onReliableHover { inside in
                    if !inside { hoveredEntryID = nil }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .enableInjection()
    }

    private var barFill: Color {
        switch mode {
        case .cpu: Theme.accent
        case .memory: Theme.chartSecondary
        }
    }

    private func barRatio(for entry: ProcessEntry) -> Double {
        switch mode {
        case .cpu:
            let peak = max(10.0, entries.compactMap(\.cpuPercent).max() ?? 10.0)
            return min(1.0, max(0.0, (entry.cpuPercent ?? 0) / peak))
        case .memory(let totalBytes):
            let peak = max(1.0, Double(entries.map(\.memoryBytes).max() ?? 1))
            let denom = totalBytes > 0 ? min(Double(totalBytes), peak * 1.15) : peak
            return min(1.0, max(0.0, Double(entry.memoryBytes) / denom))
        }
    }

    private func primaryValue(for entry: ProcessEntry) -> String {
        switch mode {
        case .cpu:
            guard let pct = entry.cpuPercent else { return DisplayFormat.unavailable }
            return DisplayFormat.percent(pct)
        case .memory:
            return DisplayFormat.byteCount(entry.memoryBytes)
        }
    }

    private func rowTooltip(_ entry: ProcessEntry) -> String {
        let cpuText = entry.cpuPercent.map { DisplayFormat.percent($0) } ?? DisplayFormat.unavailable
        let memText = DisplayFormat.byteCount(entry.memoryBytes)
        return "\(entry.name)（PID \(entry.pid)）· CPU \(cpuText) · 常驻内存 \(memText)"
    }
}

private struct ProcessRowView: View {
    private static let rankWidth: CGFloat = 18
    private static let barColumnWidth: CGFloat = 56
    private static let valueColumnWidth: CGFloat = 68
    private static let rowHeight: CGFloat = 28

    @Environment(\.colorSchemeContrast) private var contrast
    @ObserveInjection private var inject

    let rank: Int
    let entry: ProcessEntry
    let ratio: Double
    let barFill: Color
    let valueText: String
    let tooltip: String
    let isHovered: Bool
    let onHoverChanged: (Bool) -> Void

    var body: some View {
        let rowShape = RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous)

        HStack(spacing: Theme.spacing8) {
            Text(String(format: "%02d", rank))
                .font(Theme.fontMicro)
                .monospacedDigit()
                .foregroundStyle(Theme.textTertiary(for: contrast))
                .frame(width: Self.rankWidth, alignment: .leading)

            Text(entry.name)
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)

            GeometryReader { geometry in
                let barW = max(0, geometry.size.width * CGFloat(ratio))
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: Theme.radiusMicro, style: .continuous)
                        .fill(Theme.surfaceRaised)
                    if barW > 0 {
                        RoundedRectangle(cornerRadius: Theme.radiusMicro, style: .continuous)
                            .fill(barFill)
                            .frame(width: barW)
                    }
                }
            }
            .frame(width: Self.barColumnWidth, height: Theme.spacing6)
            .accessibilityHidden(true)

            Text(valueText)
                .font(Theme.fontTableNumber)
                .monospacedDigit()
                .foregroundStyle(isHovered ? Theme.textPrimary : Theme.textSecondary)
                .frame(width: Self.valueColumnWidth, alignment: .trailing)
        }
        .padding(.horizontal, Theme.spacing8)
        .frame(height: Self.rowHeight)
        .background(rowShape.fill(isHovered ? Theme.surfaceRaised : Color.clear))
        .contentShape(rowShape)
        .onReliableHover(perform: onHoverChanged)
        .help(tooltip)
        .enableInjection()
    }
}

/// 窗口底部极简本机铭牌页脚：收拢芯片、机型、系统版本、已运行时长与应用版本号。
struct SystemInfoFooter: View {
    @Environment(\.colorSchemeContrast) private var contrast
    @ObserveInjection private var inject

    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spacing12) {
            Hairline(color: Theme.borderSubtle)

            HStack(alignment: .firstTextBaseline, spacing: Theme.spacing12) {
                if let info = model.systemInfo {
                    Text(info.hardwareSummaryCaption)
                        .font(Theme.fontMicro)
                        .foregroundStyle(Theme.textTertiary(for: contrast))
                        .monospacedDigit()
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Spacer(minLength: Theme.spacing12)

                    Text("\(info.uptimeCaption) · \(AppVersion.footerCaption)")
                        .font(Theme.fontMicro)
                        .foregroundStyle(Theme.textTertiary(for: contrast))
                        .monospacedDigit()
                        .lineLimit(1)
                } else {
                    Text(model.statusError == nil ? "读取本机信息中…" : "本机信息读取失败")
                        .font(Theme.fontMicro)
                        .foregroundStyle(
                            model.statusError != nil ? Theme.danger : Theme.textTertiary(for: contrast)
                        )
                        .lineLimit(1)

                    Spacer(minLength: Theme.spacing12)

                    Text(AppVersion.footerCaption)
                        .font(Theme.fontMicro)
                        .foregroundStyle(Theme.textTertiary(for: contrast))
                        .monospacedDigit()
                        .lineLimit(1)
                }
            }
        }
        .enableInjection()
    }
}
