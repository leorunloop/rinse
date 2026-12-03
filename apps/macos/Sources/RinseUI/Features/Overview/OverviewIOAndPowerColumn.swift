import RinseContract
import SwiftUI

/// 卡片 3：网络实时上下行吞吐（含 60 秒平滑波形与量程刻度）、磁盘读写速率与电源/散热状态。
struct IOAndPowerColumn: View {
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObserveInjection private var inject

    let model: AppModel

    var body: some View {
        let net = model.network
        let diskIo = model.diskIo

        VStack(alignment: .leading, spacing: Theme.spacing12) {
            HStack(alignment: .center, spacing: Theme.spacing6) {
                Text("网络与 I/O")
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                Spacer(minLength: Theme.spacing4)
                thermalChip
            }
            .frame(height: LiveTelemetryMetrics.headerHeight)

            networkRatesRow(net: net)
                .frame(height: LiveTelemetryMetrics.valueHeight, alignment: .leading)

            NetworkTrendView(trend: model.networkTrend)

            Spacer(minLength: 0)

            VStack(alignment: .leading, spacing: Theme.spacing6) {
                diskIORow(diskIo: diskIo)
                powerRow(power: model.power)
            }
        }
        .enableInjection()
    }

    private func networkRatesRow(net: NetworkStat?) -> some View {
        let rxParts = DisplayFormat.byteRateParts(net?.rxBytesPerSec)

        return HStack(alignment: .firstTextBaseline, spacing: Theme.spacing6) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.spacing2) {
                Image(systemName: "arrow.down")
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.accent)
                Text(rxParts.value)
                    .font(Theme.fontMetric)
                    .monospacedDigit()
                    .foregroundStyle(Theme.textPrimary)
                    .contentTransition(.numericText())
                    .animation(
                        reduceMotion ? nil : .easeOut(duration: Theme.numericTransitionDuration),
                        value: rxParts.value
                    )
                if !rxParts.unit.isEmpty {
                    Text(rxParts.unit)
                        .font(Theme.fontBody)
                        .foregroundStyle(Theme.textTertiary(for: contrast))
                }
            }

            Spacer(minLength: Theme.spacing4)

            Text("↑ \(DisplayFormat.byteRate(net?.txBytesPerSec))")
                .font(Theme.fontMicro)
                .foregroundStyle(Theme.textSecondary)
                .monospacedDigit()
                .lineLimit(1)
        }
        .help(net?.totalsTooltip ?? "正在读取网络接口流量")
    }

    private func diskIORow(diskIo: DiskIoStat?) -> some View {
        HStack(spacing: Theme.spacing6) {
            Text("磁盘读写")
                .font(Theme.fontMicro)
                .foregroundStyle(Theme.textTertiary(for: contrast))
            Spacer(minLength: Theme.spacing4)
            if let diskIo {
                let read = DisplayFormat.byteRate(diskIo.readBytesPerSec)
                let write = DisplayFormat.byteRate(diskIo.writeBytesPerSec)
                Text("读 \(read) · 写 \(write)")
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textSecondary)
                    .monospacedDigit()
                    .lineLimit(1)
            } else {
                Text(DisplayFormat.unavailable)
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
            }
        }
        .help(diskIo?.totalsTooltip ?? "正在读取磁盘驱动 I/O")
    }

    private func powerRow(power: PowerStat?) -> some View {
        HStack(spacing: Theme.spacing6) {
            Text("电源")
                .font(Theme.fontMicro)
                .foregroundStyle(Theme.textTertiary(for: contrast))
            Spacer(minLength: Theme.spacing4)
            Text(power?.summaryCaption ?? DisplayFormat.unavailable)
                .font(Theme.fontMicro)
                .foregroundStyle(Theme.textSecondary)
                .monospacedDigit()
                .lineLimit(1)
        }
        .help(power?.detailTooltip ?? "正在读取电源信息")
    }

    private var thermalChip: some View {
        let state = model.thermalState
        let tint: Color =
            switch state {
            case .nominal: Theme.textSecondary
            case .fair: Theme.caution
            case .serious, .critical: Theme.danger
            @unknown default: Theme.textTertiary(for: contrast)
            }
        let background: Color =
            state == .nominal ? Theme.surfaceRaised : tint.opacity(Theme.tintFillOpacity)

        return Text("散热 \(DisplayFormat.thermalLabel(state))")
            .font(Theme.fontMicro)
            .foregroundStyle(tint)
            .padding(.horizontal, Theme.spacing8)
            .padding(.vertical, Theme.spacing2)
            .background(background)
            .clipShape(Capsule())
    }
}
