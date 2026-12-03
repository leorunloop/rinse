import SwiftUI

/// 网络近 60 秒平滑吞吐波形图：下行（海盐青曲线 + 淡填充）与上行（暖石细曲线），附动态量程标尺。
struct NetworkTrendView: View {
    private static let chartHeight: CGFloat = 44
    private static let rxStrokeWidth: CGFloat = 1.75
    private static let txStrokeWidth: CGFloat = 1.15
    private static let minPeakBytesPerSec: UInt64 = 32_000
    private static let horizontalInset: CGFloat = 2
    private static let topPlotInset: CGFloat = 14
    private static let bottomPlotInset: CGFloat = 4

    @Environment(\.colorSchemeContrast) private var contrast
    @ObserveInjection private var inject

    let trend: NetworkTrendModel

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Canvas { context, size in
                drawChart(in: &context, size: size)
            }

            if trend.samples.count >= 2 {
                Text("峰值 \(DisplayFormat.byteRate(peakRateBytesPerSec))")
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                    .monospacedDigit()
            }
        }
        .frame(height: Self.chartHeight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilitySummary)
        .enableInjection()
    }

    private var peakRateBytesPerSec: UInt64 {
        max(Self.minPeakBytesPerSec, trend.peakBytesPerSec)
    }

    private func drawChart(in context: inout GraphicsContext, size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }

        let baselineY = size.height - 1
        var baseline = Path()
        baseline.move(to: CGPoint(x: 0, y: baselineY))
        baseline.addLine(to: CGPoint(x: size.width, y: baselineY))
        context.stroke(baseline, with: .color(Theme.tick), lineWidth: Theme.hairlineWidth)

        let samples = trend.samples
        guard samples.count >= 2 else { return }

        let maxRate = Double(peakRateBytesPerSec)
        let rxPoints = points(for: samples, maxValue: maxRate, in: size) { Double($0.rxBytesPerSec) }
        let txPoints = points(for: samples, maxValue: maxRate, in: size) { Double($0.txBytesPerSec) }

        let rxPath = Path.smoothLine(through: rxPoints)
        var rxArea = rxPath
        if let first = rxPoints.first, let last = rxPoints.last {
            rxArea.addLine(to: CGPoint(x: last.x, y: baselineY))
            rxArea.addLine(to: CGPoint(x: first.x, y: baselineY))
            rxArea.closeSubpath()
        }
        context.fill(
            rxArea,
            with: .linearGradient(
                Gradient(colors: [Theme.accent.opacity(Theme.trendFillTopOpacity), Theme.accent.opacity(0)]),
                startPoint: CGPoint(x: 0, y: Self.topPlotInset),
                endPoint: CGPoint(x: 0, y: baselineY)
            )
        )

        let txPath = Path.smoothLine(through: txPoints)
        context.stroke(
            txPath,
            with: .color(Theme.chartSecondary),
            style: StrokeStyle(lineWidth: Self.txStrokeWidth, lineCap: .round, lineJoin: .round)
        )
        context.stroke(
            rxPath,
            with: .color(Theme.accent),
            style: StrokeStyle(lineWidth: Self.rxStrokeWidth, lineCap: .round, lineJoin: .round)
        )
    }

    private func points(
        for samples: [NetworkTrendModel.Sample],
        maxValue: Double,
        in size: CGSize,
        extract: (NetworkTrendModel.Sample) -> Double
    ) -> [CGPoint] {
        let usableW = max(1, size.width - Self.horizontalInset * 2)
        let usableH = max(1, size.height - Self.topPlotInset - Self.bottomPlotInset)
        let lastIndex = max(1, samples.count - 1)
        return samples.enumerated().map { idx, item in
            let x = Self.horizontalInset + (CGFloat(idx) / CGFloat(lastIndex)) * usableW
            let ratio = min(1, max(0, extract(item) / maxValue))
            let y = Self.topPlotInset + usableH * CGFloat(1.0 - ratio)
            return CGPoint(x: x, y: y)
        }
    }

    private var accessibilitySummary: String {
        guard let latest = trend.samples.last else {
            return "网络吞吐趋势，等待采样"
        }
        return "下行 \(DisplayFormat.byteRate(latest.rxBytesPerSec))，上行 \(DisplayFormat.byteRate(latest.txBytesPerSec))"
    }
}
