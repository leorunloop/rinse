import SwiftUI

/// 卡片底部嵌入式精密水线刻度轨：静息态呈两端锚点发丝刻度，激活态泛起 120Hz 微型海盐青水波与滑行光珠。
struct CardOpticalTrackView: View {
    @Environment(\.colorSchemeContrast) private var contrast

    let isActive: Bool
    let elapsed: TimeInterval
    let sweepU: Double
    let sweepStrength: Double
    let reduceMotion: Bool

    var body: some View {
        ZStack {
            Canvas { context, size in
                guard size.width > 0, size.height > 0 else { return }
                let midY = size.height / 2
                let dotRadius = ScanStageMetrics.trackEndDotSize / 2
                let startX = dotRadius
                let endX = size.width - dotRadius
                drawBaselineAndEndpoints(in: &context, startX: startX, endX: endX, midY: midY, dotRadius: dotRadius)
            }

            Canvas { context, size in
                guard size.width > 0, size.height > 0 else { return }
                let midY = size.height / 2
                let dotRadius = ScanStageMetrics.trackEndDotSize / 2
                let startX = dotRadius
                let span = max(1, size.width - dotRadius * 2)
                drawActiveRipple(in: &context, startX: startX, span: span, midY: midY)
            }
            .opacity(isActive ? 1 : 0)
            .animation(reduceMotion ? nil : ScanStageMetrics.cardAnimation, value: isActive)
        }
        .frame(height: ScanStageMetrics.trackHeight)
    }

    private func drawBaselineAndEndpoints(
        in context: inout GraphicsContext,
        startX: CGFloat,
        endX: CGFloat,
        midY: CGFloat,
        dotRadius: CGFloat
    ) {
        var line = Path()
        line.move(to: CGPoint(x: startX, y: midY))
        line.addLine(to: CGPoint(x: endX, y: midY))

        let lineColor = isActive ? Theme.accent.opacity(ScanStageMetrics.axisOpacity) : Theme.border(for: contrast)
        context.stroke(line, with: .color(lineColor), lineWidth: Theme.hairlineWidth)

        let anchorColor = isActive ? Theme.accent.opacity(ScanStageMetrics.highlightBorderOpacity) : Theme.tick
        context.fill(circlePath(center: CGPoint(x: startX, y: midY), radius: dotRadius), with: .color(anchorColor))
        context.fill(circlePath(center: CGPoint(x: endX, y: midY), radius: dotRadius), with: .color(anchorColor))
    }

    private func drawActiveRipple(in context: inout GraphicsContext, startX: CGFloat, span: CGFloat, midY: CGFloat) {
        var points: [CGPoint] = []
        var offset: CGFloat = 0
        while offset < span {
            let u = Double(offset / span)
            points.append(CGPoint(x: startX + offset, y: rippleY(u: u, midY: midY)))
            offset += ScanStageMetrics.trackStepX
        }
        points.append(CGPoint(x: startX + span, y: midY))

        let curve = Path.smoothLine(through: points)
        var fill = curve
        fill.addLine(to: CGPoint(x: startX + span, y: midY))
        fill.addLine(to: CGPoint(x: startX, y: midY))
        fill.closeSubpath()

        let extent = ScanStageMetrics.trackAmplitude
        context.fill(
            fill,
            with: .linearGradient(
                Gradient(stops: [
                    .init(color: Theme.purgeableTint.opacity(ScanStageMetrics.trackFillOpacity), location: 0),
                    .init(color: .clear, location: 0.5),
                    .init(color: Theme.purgeableTint.opacity(ScanStageMetrics.trackFillOpacity), location: 1),
                ]),
                startPoint: CGPoint(x: 0, y: midY - extent),
                endPoint: CGPoint(x: 0, y: midY + extent)
            )
        )

        context.stroke(
            curve,
            with: .color(Theme.accent),
            style: StrokeStyle(lineWidth: ScanStageMetrics.trackStrokeWidth, lineCap: .round, lineJoin: .round)
        )

        let beaconCenter = CGPoint(x: startX + span * sweepU, y: rippleY(u: sweepU, midY: midY))
        let glowRadius = ScanStageMetrics.trackBeaconGlowSize / 2
        let glowAlpha = ScanStageMetrics.trackBeaconGlowOpacity * sweepStrength
        context.fill(
            circlePath(center: beaconCenter, radius: glowRadius),
            with: .radialGradient(
                Gradient(colors: [Theme.accent.opacity(glowAlpha), .clear]),
                center: beaconCenter,
                startRadius: 0,
                endRadius: glowRadius
            )
        )
        let dotAlpha = sweepStrength
        if dotAlpha > 0.02 {
            context.fill(
                circlePath(center: beaconCenter, radius: ScanStageMetrics.trackBeaconSize / 2),
                with: .color(Theme.accent.opacity(dotAlpha))
            )
            context.fill(
                circlePath(center: beaconCenter, radius: ScanStageMetrics.focalInnerDotSize / 2),
                with: .color(Theme.waterlineHighlight.opacity(dotAlpha))
            )
        }
    }

    private func rippleY(u: Double, midY: CGFloat) -> CGFloat {
        let envelope = sin(.pi * min(1, max(0, u)))
        let distance = (u - sweepU) / ScanStageMetrics.sweepBandHalfWidth
        let boost = ScanStageMetrics.trackBaseEnergy + ScanStageMetrics.trackBoostEnergy * exp(-(distance * distance))
        let wave = sin(u * ScanStageMetrics.trackCycles * 2 * .pi - elapsed * ScanStageMetrics.trackSpeed)
        return midY + CGFloat(wave * envelope * boost) * ScanStageMetrics.trackAmplitude
    }

    private func circlePath(center: CGPoint, radius: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
    }
}

/// 激活卡片右上角 4 道极细光学微谱条：由卡片主时间线统一驱动，彻底消除独立计时器残影。
struct OpticalSpectrumMeter: View {

    let isActive: Bool
    let elapsed: TimeInterval
    let reduceMotion: Bool

    var body: some View {
        HStack(alignment: .center, spacing: ScanStageMetrics.meterBarSpacing) {
            ForEach(0..<ScanStageMetrics.meterBarCount, id: \.self) { index in
                Capsule()
                    .fill(Theme.accent)
                    .frame(
                        width: ScanStageMetrics.meterBarWidth,
                        height: barHeight(at: index)
                    )
            }
        }
        .frame(height: ScanStageMetrics.meterBarMaxHeight)
        .opacity(isActive ? 1 : 0)
        .animation(
            reduceMotion ? nil : ScanStageMetrics.cardAnimation,
            value: isActive
        )
    }

    private func barHeight(at index: Int) -> CGFloat {
        let phase = elapsed * ScanStageMetrics.meterSpeed - Double(index) * ScanStageMetrics.meterPhaseStep
        let wave = (1 + sin(phase * .pi)) / 2
        let span = ScanStageMetrics.meterBarMaxHeight - ScanStageMetrics.meterBarMinHeight
        return ScanStageMetrics.meterBarMinHeight + span * CGFloat(wave)
    }
}
