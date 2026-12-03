import SwiftUI

/// CPU 近 60 秒平滑面积图：固定纵轴 0–100%，已有样本全宽铺开、末端带实时呼吸光点；仅订阅 `CPUTrendModel`。
struct CPUTrendView: View {
    private static let chartHeight: CGFloat = 44
    private static let strokeWidth: CGFloat = 1.75
    private static let dashLength: CGFloat = 3
    private static let dashGap: CGFloat = 3
    private static let maxPercent = 100.0
    private static let midPercent = 50.0
    private static let dotDiameter: CGFloat = 6
    private static let pulseScale: CGFloat = 2.1
    private static let pulseOpacity = 0.45

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isPulsing = false
    @ObserveInjection private var inject

    let trend: CPUTrendModel

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            ZStack(alignment: .topLeading) {
                Canvas { context, canvasSize in
                    drawChart(in: &context, size: canvasSize)
                }

                if let latest = latestPoint(in: size) {
                    liveDot(at: latest)
                }
            }
        }
        .frame(height: Self.chartHeight)
        .onAppear {
            startPulseIfNeeded()
        }
        .onChange(of: reduceMotion) { _, _ in
            startPulseIfNeeded()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilitySummary)
        .enableInjection()
    }

    private func liveDot(at point: CGPoint) -> some View {
        ZStack {
            if !reduceMotion {
                Circle()
                    .fill(Theme.accent.opacity(isPulsing ? 0 : Self.pulseOpacity))
                    .frame(width: Self.dotDiameter, height: Self.dotDiameter)
                    .scaleEffect(isPulsing ? Self.pulseScale : 1)
            }
            Circle()
                .fill(Theme.accent)
                .frame(width: Self.dotDiameter, height: Self.dotDiameter)
        }
        .position(point)
        .allowsHitTesting(false)
    }

    private func startPulseIfNeeded() {
        guard !reduceMotion else {
            isPulsing = false
            return
        }
        isPulsing = false
        withAnimation(.easeOut(duration: Theme.pulseDuration).repeatForever(autoreverses: false)) {
            isPulsing = true
        }
    }

    private func drawChart(in context: inout GraphicsContext, size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }

        let topInset = Self.dotDiameter / 2 + 1
        let bottomY = size.height
        let drawableHeight = max(1, bottomY - topInset)
        let dashStyle = StrokeStyle(
            lineWidth: Theme.hairlineWidth,
            dash: [Self.dashLength, Self.dashGap]
        )

        // 50% 中线：标出固定量纲，不伪造平直线。
        let midY = yPosition(for: Self.midPercent, topInset: topInset, drawableHeight: drawableHeight)
        var midline = Path()
        midline.move(to: CGPoint(x: 0, y: midY))
        midline.addLine(to: CGPoint(x: size.width, y: midY))
        context.stroke(midline, with: .color(Theme.tick), style: dashStyle)

        let points = samplePoints(in: size, topInset: topInset, drawableHeight: drawableHeight)
        guard points.count >= 2 else { return }

        let linePath = Path.smoothLine(through: points)
        var areaPath = linePath
        if let last = points.last, let first = points.first {
            areaPath.addLine(to: CGPoint(x: last.x, y: bottomY))
            areaPath.addLine(to: CGPoint(x: first.x, y: bottomY))
            areaPath.closeSubpath()
        }

        let gradient = Gradient(colors: [
            Theme.accent.opacity(Theme.trendFillTopOpacity),
            Theme.accent.opacity(0),
        ])
        context.fill(
            areaPath,
            with: .linearGradient(
                gradient,
                startPoint: CGPoint(x: 0, y: topInset),
                endPoint: CGPoint(x: 0, y: bottomY)
            )
        )

        context.stroke(
            linePath,
            with: .color(Theme.accent),
            style: StrokeStyle(lineWidth: Self.strokeWidth, lineCap: .round, lineJoin: .round)
        )
    }

    /// 已有 ≥ 2 帧时全宽均匀铺开，消除左半空洞；仅有 1 帧时停在右端呼吸光点处。
    private func samplePoints(in size: CGSize, topInset: CGFloat, drawableHeight: CGFloat) -> [CGPoint] {
        let samples = trend.samples
        guard !samples.isEmpty else { return [] }
        let horizontalInset = Self.dotDiameter / 2 + 1
        let usableWidth = max(1, size.width - horizontalInset * 2)

        if samples.count == 1 {
            let x = horizontalInset + usableWidth
            let y = yPosition(for: samples[0], topInset: topInset, drawableHeight: drawableHeight)
            return [CGPoint(x: x, y: y)]
        }

        let lastIndex = samples.count - 1
        return samples.enumerated().map { index, usage in
            let x = horizontalInset + (CGFloat(index) / CGFloat(lastIndex)) * usableWidth
            let y = yPosition(for: usage, topInset: topInset, drawableHeight: drawableHeight)
            return CGPoint(x: x, y: y)
        }
    }

    private func latestPoint(in size: CGSize) -> CGPoint? {
        guard size.width > 0, size.height > 0 else { return nil }
        let topInset = Self.dotDiameter / 2 + 1
        let drawableHeight = max(1, size.height - topInset)
        return samplePoints(in: size, topInset: topInset, drawableHeight: drawableHeight).last
    }

    private func yPosition(for percent: Double, topInset: CGFloat, drawableHeight: CGFloat) -> CGFloat {
        let clamped = min(Self.maxPercent, max(0, percent))
        return topInset + drawableHeight * CGFloat(1.0 - clamped / Self.maxPercent)
    }

    private var accessibilitySummary: String {
        guard let latest = trend.samples.last else {
            return "CPU 使用率趋势，样本累积中"
        }
        let seconds = trend.isFull ? CPUSampleHistory.capacity : trend.coveredSeconds
        return "近 \(seconds) 秒 CPU 使用率趋势，当前 \(DisplayFormat.percent(latest))"
    }
}
