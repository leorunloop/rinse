import RinseContract
import SwiftUI

/// 容量轴上的一个刻度标记。
struct CapacityGaugeTick: Equatable, Sendable {
    let fraction: Double
    let label: String
    let showsLabel: Bool
}

/// 容量轴的自适应刻度计算（纯函数，覆盖 256 GB – 4 TB+）。
struct CapacityGaugeScale: Equatable, Sendable {
    /// 末整步长距离右端小于此比例时隐藏文字，防止与总容量刻度重叠。
    static let overlapHideThreshold = 0.12

    private static let bytesPerGB: UInt64 = 1_000_000_000

    let stepBytes: UInt64
    let ticks: [CapacityGaugeTick]

    /// 根据总容量选择刻度步长，确保整条轴维持 4–6 个刻度。
    static func stepBytes(for totalBytes: UInt64) -> UInt64 {
        if totalBytes <= 300 * bytesPerGB { return 50 * bytesPerGB }
        if totalBytes <= 600 * bytesPerGB { return 100 * bytesPerGB }
        if totalBytes <= 1_500 * bytesPerGB { return 250 * bytesPerGB }
        if totalBytes <= 3_000 * bytesPerGB { return 500 * bytesPerGB }
        return 1_000 * bytesPerGB
    }

    /// 生成刻度列表；`totalBytes == 0` 时返回空列表（用于未就绪空底槽）。
    static func make(totalBytes: UInt64) -> CapacityGaugeScale {
        guard totalBytes > 0 else {
            return CapacityGaugeScale(stepBytes: 0, ticks: [])
        }
        let step = stepBytes(for: totalBytes)
        var ticks = [CapacityGaugeTick(fraction: 0, label: "0", showsLabel: true)]
        var mark = step
        while mark < totalBytes {
            let fraction = Double(mark) / Double(totalBytes)
            let showsLabel = (1.0 - fraction) >= overlapHideThreshold
            let label = DisplayFormat.groupedCount(mark / bytesPerGB)
            ticks.append(CapacityGaugeTick(fraction: fraction, label: label, showsLabel: showsLabel))
            mark += step
        }
        ticks.append(
            CapacityGaugeTick(
                fraction: 1.0,
                label: DisplayFormat.byteCount(totalBytes),
                showsLabel: true
            )
        )
        return CapacityGaugeScale(stepBytes: step, ticks: ticks)
    }
}

/// 轴内单个区段的水平位置与宽度。
struct CapacityGaugeSegment: Equatable, Sendable {
    let minX: CGFloat
    let width: CGFloat

    var midX: CGFloat { minX + width / 2 }
}

/// 容量轴三段布局（已用 | 真可写 | 可清除）的纯几何计算。
struct CapacityGaugeLayout: Equatable, Sendable {
    let used: CapacityGaugeSegment?
    let writable: CapacityGaugeSegment?
    let purgeable: CapacityGaugeSegment?

    var purgeableMidX: CGFloat? { purgeable?.midX }

    /// 按系统容量守恒计算各段水平区间；零值段隐藏，非零可清除段保底 `minPurgeableWidth`。
    static func compute(
        disk: DiskStat?,
        axisWidth: CGFloat,
        gap: CGFloat = Theme.spacing2,
        minPurgeableWidth: CGFloat = Theme.spacing2
    ) -> CapacityGaugeLayout {
        guard let disk, disk.totalBytes > 0, axisWidth > 0 else {
            return CapacityGaugeLayout(used: nil, writable: nil, purgeable: nil)
        }
        let important = min(disk.importantAvailableBytes, disk.totalBytes)
        let available = min(disk.availableBytes, important)
        let usedBytes = disk.totalBytes - important
        let writableBytes = available
        let purgeableBytes = important - available

        let activeCount = [usedBytes > 0, writableBytes > 0, purgeableBytes > 0].filter(\.self).count
        let totalGap = CGFloat(max(0, activeCount - 1)) * gap
        let usableWidth = max(0, axisWidth - totalGap)
        let total = Double(disk.totalBytes)

        var usedWidth = usedBytes > 0 ? usableWidth * CGFloat(Double(usedBytes) / total) : 0
        var writableWidth = writableBytes > 0 ? usableWidth * CGFloat(Double(writableBytes) / total) : 0
        var purgeableWidth = purgeableBytes > 0 ? usableWidth * CGFloat(Double(purgeableBytes) / total) : 0

        if purgeableBytes > 0, purgeableWidth < minPurgeableWidth {
            let floored = min(minPurgeableWidth, usableWidth)
            var deficit = floored - purgeableWidth
            purgeableWidth = floored
            let takeFromWritable = min(writableWidth, deficit)
            writableWidth -= takeFromWritable
            deficit -= takeFromWritable
            if deficit > 0 {
                usedWidth = max(0, usedWidth - deficit)
            }
        }

        var cursor: CGFloat = 0
        let usedSegment: CapacityGaugeSegment? =
            if usedBytes > 0 {
                CapacityGaugeSegment(minX: cursor, width: usedWidth)
            } else {
                nil
            }
        if usedSegment != nil { cursor += usedWidth + gap }

        let writableSegment: CapacityGaugeSegment? =
            if writableBytes > 0 {
                CapacityGaugeSegment(minX: cursor, width: writableWidth)
            } else {
                nil
            }
        if writableSegment != nil { cursor += writableWidth + gap }

        let purgeableSegment: CapacityGaugeSegment? =
            if purgeableBytes > 0 {
                CapacityGaugeSegment(minX: cursor, width: purgeableWidth)
            } else {
                nil
            }

        return CapacityGaugeLayout(used: usedSegment, writable: writableSegment, purgeable: purgeableSegment)
    }
}

/// 磁盘 20pt 器物槽位存储条：已用 → 2pt 间隙 → 可清除 → 温石真可写底槽，扫描中带克制浅青扫光。
struct CapacityGauge: View {
    private static let barHeight: CGFloat = 20
    private static let shimmerBandWidth: CGFloat = 140
    private static let shimmerOpacity = 0.28

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObserveInjection private var inject
    @State private var shimmerPhase: CGFloat = -1

    let disk: DiskStat?
    let isScanning: Bool
    let hasReadError: Bool

    init(disk: DiskStat?, isScanning: Bool = false, hasReadError: Bool = false) {
        self.disk = disk
        self.isScanning = isScanning
        self.hasReadError = hasReadError
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.radiusMediumGauge, style: .continuous)

        GeometryReader { geometry in
            let axisWidth = geometry.size.width
            let layout = CapacityGaugeLayout.compute(disk: disk, axisWidth: axisWidth)
            let usedWidth = layout.used?.width ?? 0
            let purgeableX = usedWidth + (layout.used != nil ? Theme.spacing2 : 0)

            ZStack(alignment: .leading) {
                shape
                    .fill(Theme.surfaceRaised)
                    .frame(width: axisWidth, height: Self.barHeight)
                    .overlay(alignment: .top) {
                        Rectangle()
                            .fill(Theme.gaugeInnerShadow)
                            .frame(height: Theme.hairlineWidth)
                    }

                if let used = layout.used {
                    Rectangle()
                        .fill(Theme.accent)
                        .frame(width: used.width, height: Self.barHeight)
                        .overlay(alignment: .trailing) {
                            if used.width > Theme.waterlineHighlightWidth {
                                Rectangle()
                                    .fill(Theme.waterlineHighlight)
                                    .frame(width: Theme.waterlineHighlightWidth)
                            }
                        }
                }

                if let purgeable = layout.purgeable {
                    Rectangle()
                        .fill(Theme.purgeableTint)
                        .frame(width: purgeable.width, height: Self.barHeight)
                        .offset(x: purgeableX)
                }

                if isScanning, !reduceMotion {
                    shimmerOverlay(axisWidth: axisWidth)
                }
            }
            .clipShape(shape)
            .overlay {
                let borderColor = contrast == .increased ? Theme.border(for: contrast) : Theme.borderSubtle
                shape.strokeBorder(borderColor, lineWidth: Theme.hairlineWidth)
            }
            .animation(reduceMotion ? nil : Theme.gentleSpring, value: disk)
        }
        .frame(height: Self.barHeight)
        .onChange(of: isScanning, initial: true) { _, scanning in
            updateShimmer(isActive: scanning)
        }
        .onChange(of: reduceMotion) { _, _ in
            updateShimmer(isActive: isScanning)
        }
        .help(hoverTooltip)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilitySummary)
        .enableInjection()
    }

    private func shimmerOverlay(axisWidth: CGFloat) -> some View {
        let travel = axisWidth + Self.shimmerBandWidth
        return LinearGradient(
            colors: [.clear, Theme.onAccent.opacity(Self.shimmerOpacity), .clear],
            startPoint: .leading,
            endPoint: .trailing
        )
        .frame(width: Self.shimmerBandWidth, height: Self.barHeight)
        .offset(x: shimmerPhase * travel)
        .allowsHitTesting(false)
    }

    private func updateShimmer(isActive: Bool) {
        guard isActive, !reduceMotion else {
            shimmerPhase = -1
            return
        }
        shimmerPhase = -0.35
        withAnimation(.linear(duration: Theme.shimmerDuration).repeatForever(autoreverses: false)) {
            shimmerPhase = 1.15
        }
    }

    private var hoverTooltip: String {
        guard let disk else {
            return hasReadError ? "读取磁盘容量失败" : "正在读取磁盘容量"
        }
        let writable = DisplayFormat.byteCount(disk.availableBytes)
        let used = DisplayFormat.byteCount(disk.usedBytes)
        if disk.purgeableBytes > 0 {
            let purgeable = DisplayFormat.byteCount(disk.purgeableBytes)
            return "真可写 \(writable) · 已用 \(used) · 可清除 \(purgeable)"
        }
        return "真可写 \(writable) · 已用 \(used)"
    }

    private var accessibilitySummary: String {
        guard let disk else {
            return hasReadError ? "磁盘容量读取失败" : "磁盘容量读取中"
        }
        let available = DisplayFormat.byteCount(disk.importantAvailableBytes)
        let total = DisplayFormat.byteCount(disk.totalBytes)
        let used = DisplayFormat.byteCount(disk.usedBytes)
        if disk.purgeableBytes > 0 {
            let purgeable = DisplayFormat.byteCount(disk.purgeableBytes)
            return "磁盘可用 \(available)，共 \(total)，已用 \(used)，其中可清除 \(purgeable)"
        }
        return "磁盘可用 \(available)，共 \(total)，已用 \(used)"
    }
}
