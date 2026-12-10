import RinseContract
import SwiftUI

/// 中段三列全量硬件遥测 Bento 卡片区：CPU、内存与 Swap、网络与磁盘 I/O（三卡等高悬浮）。
struct OverviewLiveColumns: View {
    @ObserveInjection private var inject

    let model: AppModel

    var body: some View {
        HStack(alignment: .top, spacing: Theme.spacing16) {
            OverviewBentoCard {
                CPULiveColumn(model: model)
            }

            OverviewBentoCard {
                MemoryLiveColumn(model: model)
            }

            OverviewBentoCard {
                IOAndPowerColumn(model: model)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .enableInjection()
    }
}

enum LiveTelemetryMetrics {
    static let headerHeight: CGFloat = Theme.buttonHeight
    static let valueHeight: CGFloat = 32
    static let barHeight: CGFloat = 10
    static let swapBarHeight: CGFloat = 6
    static let coreBarsHeight: CGFloat = 26
    static let dotSize: CGFloat = 6
}

// MARK: - 卡片 1：CPU 全景（总占比 + 用户/内核 + 60 秒趋势 + 每核柱阵 + 平均负载）

private struct CPULiveColumn: View {
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObserveInjection private var inject

    let model: AppModel

    var body: some View {
        let cpu = model.cpu
        let sys = model.systemInfo

        VStack(alignment: .leading, spacing: Theme.spacing12) {
            HStack(alignment: .center, spacing: Theme.spacing6) {
                Text("CPU")
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                if let cpu, cpu.cores > 0 {
                    Text("· \(cpu.cores) 核")
                        .font(Theme.fontCaption)
                        .foregroundStyle(Theme.textTertiary(for: contrast))
                }
                Spacer(minLength: Theme.spacing4)
                if let loadText = sys?.loadCaption {
                    Text(loadText)
                        .font(Theme.fontMicro)
                        .foregroundStyle(Theme.textTertiary(for: contrast))
                        .monospacedDigit()
                        .lineLimit(1)
                }
            }
            .frame(height: LiveTelemetryMetrics.headerHeight)

            HStack(alignment: .firstTextBaseline, spacing: Theme.spacing6) {
                HStack(alignment: .firstTextBaseline, spacing: Theme.spacing2) {
                    let valueText = cpu.map { DisplayFormat.oneDecimal($0.usagePercent) } ?? DisplayFormat.unavailable
                    Text(valueText)
                        .font(Theme.fontMetric)
                        .monospacedDigit()
                        .foregroundStyle(Theme.textPrimary)
                        .contentTransition(.numericText())
                        .animation(
                            reduceMotion ? nil : .easeOut(duration: Theme.numericTransitionDuration),
                            value: valueText
                        )
                    if cpu != nil {
                        Text("%")
                            .font(Theme.fontBody)
                            .foregroundStyle(Theme.textTertiary(for: contrast))
                    }
                }

                Spacer(minLength: Theme.spacing4)

                if let cpu {
                    let userText = DisplayFormat.oneDecimal(cpu.userPercent)
                    let sysText = DisplayFormat.oneDecimal(cpu.systemPercent)
                    Text("用户 \(userText) · 系统 \(sysText)")
                        .font(Theme.fontMicro)
                        .foregroundStyle(Theme.textSecondary)
                        .monospacedDigit()
                        .lineLimit(1)
                }
            }
            .frame(height: LiveTelemetryMetrics.valueHeight, alignment: .leading)

            CPUTrendView(trend: model.cpuTrend)

            Spacer(minLength: 0)

            PerCoreBarsView(usages: model.cpuCoresPercent, coreCountHint: Int(cpu?.cores ?? 0))
                .frame(height: LiveTelemetryMetrics.coreBarsHeight)
        }
        .enableInjection()
    }
}

private struct PerCoreBarsView: View {
    private static let fullPercent = 100.0

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObserveInjection private var inject

    let usages: [Double]
    let coreCountHint: Int

    var body: some View {
        let count = usages.isEmpty ? max(0, coreCountHint) : usages.count
        Group {
            if count == 0 {
                Text("按核占用等待采样…")
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(alignment: .bottom, spacing: Theme.spacing4) {
                    ForEach(0..<count, id: \.self) { index in
                        let pct = index < usages.count ? min(Self.fullPercent, max(0, usages[index])) : 0
                        coreBar(index: index, percent: pct)
                    }
                }
                .animation(reduceMotion ? nil : Theme.gentleSpring, value: usages)
                .help(tooltipText)
            }
        }
        .enableInjection()
    }

    private func coreBar(index: Int, percent: Double) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.radiusMicro, style: .continuous)
        let hasSample = index < usages.count

        return GeometryReader { geometry in
            let height = geometry.size.height
            let fillHeight = hasSample ? max(Theme.spacing2, height * CGFloat(percent / Self.fullPercent)) : 0
            ZStack(alignment: .bottom) {
                shape.fill(Theme.surfaceRaised)
                if fillHeight > 0 {
                    shape
                        .fill(Theme.accent)
                        .frame(height: fillHeight)
                }
            }
        }
        .accessibilityLabel("核心 \(index) \(DisplayFormat.percent(percent))")
    }

    private var tooltipText: String {
        guard !usages.isEmpty else { return "等待按核 CPU 采样" }
        return usages.enumerated()
            .map { idx, pct in "C\(idx) \(DisplayFormat.percent(pct))" }
            .joined(separator: " · ")
    }
}

// MARK: - 卡片 2：内存四分解与 Swap

private struct MemoryLiveColumn: View {
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObserveInjection private var inject

    let model: AppModel
    @State private var isShowingDrain = false

    var body: some View {
        let memory = model.memory

        VStack(alignment: .leading, spacing: Theme.spacing12) {
            HStack(alignment: .center, spacing: Theme.spacing6) {
                Text("内存")
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                if let memory {
                    Text("· \(DisplayFormat.byteCount(memory.totalBytes))")
                        .font(Theme.fontCaption)
                        .foregroundStyle(Theme.textTertiary(for: contrast))
                        .monospacedDigit()
                }
                Spacer(minLength: Theme.spacing4)
                if let memory {
                    pressureBadge(memory.pressure)
                }
                Button("释放") { isShowingDrain = true }
                    .buttonStyle(TextButtonStyle(tint: releaseTint(memory?.pressure)))
                    .disabled(model.engineIncompatibilityMessage != nil)
                    .accessibilityLabel("释放内存")
            }
            .frame(height: LiveTelemetryMetrics.headerHeight)

            HStack(alignment: .firstTextBaseline, spacing: Theme.spacing6) {
                HStack(alignment: .firstTextBaseline, spacing: Theme.spacing2) {
                    let valueText =
                        memory.map { DisplayFormat.oneDecimal($0.usedPercent) } ?? DisplayFormat.unavailable
                    Text(valueText)
                        .font(Theme.fontMetric)
                        .monospacedDigit()
                        .foregroundStyle(Theme.textPrimary)
                        .contentTransition(.numericText())
                        .animation(
                            reduceMotion ? nil : .easeOut(duration: Theme.numericTransitionDuration),
                            value: valueText
                        )
                    if memory != nil {
                        Text("%")
                            .font(Theme.fontBody)
                            .foregroundStyle(Theme.textTertiary(for: contrast))
                    }
                }
                Spacer(minLength: Theme.spacing4)
                if let memory {
                    Text("已用 \(DisplayFormat.byteCount(memory.usedBytes))")
                        .font(Theme.fontMicro)
                        .foregroundStyle(Theme.textSecondary)
                        .monospacedDigit()
                }
            }
            .frame(height: LiveTelemetryMetrics.valueHeight, alignment: .leading)

            memoryBar(memory: memory)

            breakdownGrid(memory: memory)

            Spacer(minLength: 0)

            SwapCompactRow(memory: memory)
        }
        .sheet(isPresented: $isShowingDrain) {
            MemoryDrainSheet(model: model.memoryDrain, isPresented: $isShowingDrain)
        }
        .enableInjection()
    }

    @ViewBuilder
    private func breakdownGrid(memory: MemoryStat?) -> some View {
        if let memory {
            VStack(spacing: Theme.spacing6) {
                HStack(spacing: Theme.spacing8) {
                    breakdownItem(color: Theme.memoryAppFill, label: "App", bytes: memory.appBytes)
                    breakdownItem(color: Theme.chartSecondary, label: "联动", bytes: memory.wiredBytes)
                }
                HStack(spacing: Theme.spacing8) {
                    breakdownItem(color: Theme.chartTertiary, label: "压缩", bytes: memory.compressedBytes)
                    breakdownItem(color: Theme.chartCache, label: "缓存", bytes: memory.fileCacheBytes)
                }
            }
        } else {
            Text(model.statusError == nil ? "读取内存分解中…" : "读取失败")
                .font(Theme.fontMicro)
                .foregroundStyle(model.statusError == nil ? Theme.textTertiary(for: contrast) : Theme.danger)
        }
    }

    private func breakdownItem(color: Color, label: String, bytes: UInt64) -> some View {
        HStack(spacing: Theme.spacing4) {
            Circle()
                .fill(color)
                .frame(width: LiveTelemetryMetrics.dotSize, height: LiveTelemetryMetrics.dotSize)
            Text(label)
                .font(Theme.fontMicro)
                .foregroundStyle(Theme.textTertiary(for: contrast))
            Spacer(minLength: Theme.spacing2)
            Text(DisplayFormat.byteCount(bytes))
                .font(Theme.fontMicro)
                .foregroundStyle(Theme.textSecondary)
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity)
    }

    private func releaseTint(_ pressure: PressureLevel?) -> Color? {
        switch pressure {
        case .warning: Theme.caution
        case .critical: Theme.danger
        case .normal, .unknown, .none: nil
        }
    }

    private func pressureBadge(_ pressure: PressureLevel) -> some View {
        let tint: Color =
            switch pressure {
            case .normal: Theme.textSecondary
            case .warning: Theme.caution
            case .critical: Theme.danger
            case .unknown: Theme.textTertiary(for: contrast)
            }
        let background: Color =
            switch pressure {
            case .normal, .unknown: Theme.surfaceRaised
            case .warning, .critical: tint.opacity(Theme.tintFillOpacity)
            }

        return Text(pressure.label)
            .font(Theme.fontMicro)
            .foregroundStyle(tint)
            .padding(.horizontal, Theme.spacing8)
            .padding(.vertical, Theme.spacing2)
            .background(background)
            .clipShape(Capsule())
    }

    private func memoryBar(memory: MemoryStat?) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous)

        return GeometryReader { geometry in
            let width = geometry.size.width
            let total = Double(memory?.totalBytes ?? 0)
            let appW = total > 0 ? width * CGFloat(Double(memory?.appBytes ?? 0) / total) : 0
            let wiredW = total > 0 ? width * CGFloat(Double(memory?.wiredBytes ?? 0) / total) : 0
            let compW = total > 0 ? width * CGFloat(Double(memory?.compressedBytes ?? 0) / total) : 0
            let cacheW = total > 0 ? width * CGFloat(Double(memory?.fileCacheBytes ?? 0) / total) : 0

            HStack(spacing: Theme.spacing2) {
                if appW > 0 { Rectangle().fill(Theme.memoryAppFill).frame(width: appW) }
                if wiredW > 0 { Rectangle().fill(Theme.chartSecondary).frame(width: wiredW) }
                if compW > 0 { Rectangle().fill(Theme.chartTertiary).frame(width: compW) }
                if cacheW > 0 { Rectangle().fill(Theme.chartCache).frame(width: cacheW) }
                Spacer(minLength: 0)
            }
            .frame(width: width, height: LiveTelemetryMetrics.barHeight, alignment: .leading)
            .background(Theme.surfaceRaised)
            .clipShape(shape)
            .overlay {
                if contrast == .increased {
                    shape.strokeBorder(Theme.border(for: contrast), lineWidth: Theme.hairlineWidth)
                }
            }
            .animation(reduceMotion ? nil : Theme.gentleSpring, value: memory)
        }
        .frame(height: LiveTelemetryMetrics.barHeight)
        .accessibilityHidden(true)
    }
}

private struct SwapCompactRow: View {
    private static let explanationWidth: CGFloat = 300
    private static let explanationLineSpacing: CGFloat = 3
    private static let swapExplanation = """
        Swap（交换内存）是磁盘上的备用内存：物理内存不够时，系统把不常用的内存页换到这里。\
        macOS 的 swap 总量会按需增长，所以这里报字节而不报百分比。\
        占用高通常说明内存吃紧，但清理工具无法直接「清 swap」。
        """

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var isShowingExplanation = false
    @ObserveInjection private var inject

    let memory: MemoryStat?

    var body: some View {
        let ratio: Double =
            if let memory, memory.swapTotalBytes > 0 {
                min(1, Double(memory.swapUsedBytes) / Double(memory.swapTotalBytes))
            } else {
                0
            }

        VStack(alignment: .leading, spacing: Theme.spacing4) {
            HStack(spacing: Theme.spacing4) {
                Text("Swap")
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                Button {
                    isShowingExplanation.toggle()
                } label: {
                    Image(systemName: "info.circle")
                        .font(Theme.fontInlineIcon)
                        .foregroundStyle(Theme.textTertiary(for: contrast))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Swap 说明")
                .popover(isPresented: $isShowingExplanation) {
                    Text(Self.swapExplanation)
                        .font(Theme.fontCaption)
                        .foregroundStyle(Theme.textPrimary)
                        .lineSpacing(Self.explanationLineSpacing)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(width: Self.explanationWidth, alignment: .leading)
                        .padding(Theme.spacing16)
                        .background(reduceTransparency ? Theme.surface : Color.clear)
                }
                Spacer(minLength: Theme.spacing4)
                if let memory {
                    let used = DisplayFormat.byteCount(memory.swapUsedBytes)
                    let total = DisplayFormat.byteCount(memory.swapTotalBytes)
                    Text("\(used) / \(total)")
                        .font(Theme.fontMicro)
                        .foregroundStyle(Theme.textSecondary)
                        .monospacedDigit()
                } else {
                    Text(DisplayFormat.unavailable)
                        .font(Theme.fontMicro)
                        .foregroundStyle(Theme.textTertiary(for: contrast))
                }
            }

            GeometryReader { geometry in
                let shape = RoundedRectangle(cornerRadius: Theme.radiusMicro, style: .continuous)
                let fillWidth = geometry.size.width * CGFloat(ratio)
                ZStack(alignment: .leading) {
                    shape.fill(Theme.surfaceRaised)
                    if fillWidth > 0 {
                        shape
                            .fill(Theme.swapFill)
                            .frame(width: fillWidth)
                    }
                }
            }
            .frame(height: LiveTelemetryMetrics.swapBarHeight)
            .accessibilityHidden(true)
        }
        .enableInjection()
    }
}
