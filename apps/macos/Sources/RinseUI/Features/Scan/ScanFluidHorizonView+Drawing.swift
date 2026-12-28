import SwiftUI

/// 水线舞台的分层绘制：光晕、参考轴、焦点光柱、丝绸波形与光尘。
///
/// 绘制逻辑与视图骨架分开放，`ScanFluidHorizonView` 只负责时间源与画布生命周期。
extension ScanFluidHorizonView {
    func drawStage(
        in context: inout GraphicsContext,
        size: CGSize,
        elapsed: TimeInterval,
        focusU: Double,
        yShift: CGFloat,
        animated: Bool,
        contrast: ColorSchemeContrast
    ) {
        guard size.width > 0, size.height > 0 else { return }

        let midY = size.height * ScanStageMetrics.horizonBaselineFraction + yShift
        let focusX = size.width * focusU
        let focalY = ribbonY(u: focusU, midY: midY, elapsed: elapsed, focusU: focusU, spec: Self.coreCrestSpec)

        drawAmbientGlow(in: &context, focusX: focusX, midY: midY, focalY: focalY)
        drawHorizonAxis(in: &context, size: size, midY: midY, contrast: contrast)
        drawVerticalOpticalBeam(in: &context, size: size, focusX: focusX, focalY: focalY)

        for spec in Self.silkLayers {
            drawRibbon(in: &context, size: size, midY: midY, elapsed: elapsed, focusU: focusU, spec: spec)
        }

        if animated {
            drawCausticMotes(in: &context, size: size, anchorY: focalY, elapsed: elapsed, focusU: focusU)
        }
        drawFocalBeacon(in: &context, focusX: focusX, focalY: focalY)
    }

    /// 清理入口页的静止待命态：只保留淡参考轴与 3 层平缓丝绸水波，不画焦点光柱与光珠。
    func drawRestingStage(
        in context: inout GraphicsContext,
        size: CGSize,
        contrast: ColorSchemeContrast
    ) {
        guard size.width > 0, size.height > 0 else { return }

        let midY = size.height * ScanStageMetrics.horizonBaselineFraction
        drawHorizonAxis(in: &context, size: size, midY: midY, contrast: contrast)

        for spec in Self.restingSilkLayers {
            drawRibbon(
                in: &context,
                size: size,
                midY: midY,
                elapsed: 0,
                focusU: nil,
                spec: spec
            )
        }
    }

    func drawAmbientGlow(
        in context: inout GraphicsContext,
        focusX: CGFloat,
        midY: CGFloat,
        focalY: CGFloat
    ) {
        let glowY = (midY + focalY) / 2
        let center = CGPoint(x: focusX, y: glowY)
        let radius = ScanStageMetrics.glowRadius
        let gradient = Gradient(colors: [Theme.purgeableTint.opacity(ScanStageMetrics.glowOpacity), .clear])
        context.fill(
            circlePath(center: center, radius: radius),
            with: .radialGradient(gradient, center: center, startRadius: 0, endRadius: radius)
        )
    }

    func drawHorizonAxis(
        in context: inout GraphicsContext, size: CGSize, midY: CGFloat, contrast: ColorSchemeContrast
    ) {
        var axis = Path()
        axis.move(to: CGPoint(x: 0, y: midY))
        axis.addLine(to: CGPoint(x: size.width, y: midY))

        let axisColor = Theme.border(for: contrast).opacity(ScanStageMetrics.axisOpacity)
        let axisGradient = Gradient(stops: [
            .init(color: .clear, location: 0),
            .init(color: axisColor, location: 0.2),
            .init(color: axisColor, location: 0.8),
            .init(color: .clear, location: 1),
        ])
        context.stroke(
            axis,
            with: .linearGradient(
                axisGradient, startPoint: CGPoint(x: 0, y: midY), endPoint: CGPoint(x: size.width, y: midY)),
            lineWidth: Theme.hairlineWidth
        )
    }

    func drawVerticalOpticalBeam(
        in context: inout GraphicsContext,
        size: CGSize,
        focusX: CGFloat,
        focalY: CGFloat
    ) {
        let washHalfWidth = ScanStageMetrics.focalBeamGlowWidth / 2
        let washRect = CGRect(
            x: focusX - washHalfWidth,
            y: focalY,
            width: ScanStageMetrics.focalBeamGlowWidth,
            height: max(0, size.height - focalY)
        )
        context.fill(
            Path(washRect),
            with: .linearGradient(
                Gradient(colors: [Theme.purgeableTint.opacity(ScanStageMetrics.focalBeamWashOpacity), .clear]),
                startPoint: CGPoint(x: focusX, y: focalY),
                endPoint: CGPoint(x: focusX, y: size.height)
            )
        )

        var beam = Path()
        beam.move(to: CGPoint(x: focusX, y: focalY))
        beam.addLine(to: CGPoint(x: focusX, y: size.height))
        context.stroke(
            beam,
            with: .linearGradient(
                Gradient(colors: [Theme.accent.opacity(ScanStageMetrics.focalBeamOpacity), .clear]),
                startPoint: CGPoint(x: focusX, y: focalY),
                endPoint: CGPoint(x: focusX, y: size.height)
            ),
            lineWidth: ScanStageMetrics.focalBeamWidth
        )
    }

    func drawFocalBeacon(in context: inout GraphicsContext, focusX: CGFloat, focalY: CGFloat) {
        let center = CGPoint(x: focusX, y: focalY)
        let haloRadius = ScanStageMetrics.focalGlowSize / 2
        context.fill(
            circlePath(center: center, radius: haloRadius),
            with: .radialGradient(
                Gradient(colors: [Theme.accent.opacity(ScanStageMetrics.focalGlowOpacity), .clear]),
                center: center,
                startRadius: 0,
                endRadius: haloRadius
            )
        )
        context.fill(circlePath(center: center, radius: ScanStageMetrics.focalDotSize / 2), with: .color(Theme.accent))
        context.fill(
            circlePath(center: center, radius: ScanStageMetrics.focalInnerDotSize / 2),
            with: .color(Theme.waterlineHighlight)
        )
    }

    func drawRibbon(
        in context: inout GraphicsContext,
        size: CGSize,
        midY: CGFloat,
        elapsed: TimeInterval,
        focusU: Double?,
        spec: SilkSpec
    ) {
        let width = size.width
        var points: [CGPoint] = []
        var x: CGFloat = 0

        while x < width {
            let u = Double(x / width)
            points.append(CGPoint(x: x, y: ribbonY(u: u, midY: midY, elapsed: elapsed, focusU: focusU, spec: spec)))
            x += ScanStageMetrics.waveStepX
        }
        points.append(CGPoint(x: width, y: ribbonY(u: 1, midY: midY, elapsed: elapsed, focusU: focusU, spec: spec)))

        let linePath = Path.smoothLine(through: points)
        var fillPath = linePath
        fillPath.addLine(to: CGPoint(x: width, y: midY))
        fillPath.addLine(to: CGPoint(x: 0, y: midY))
        fillPath.closeSubpath()

        let maxExtent = spec.amplitude * ScanStageMetrics.symmetricalFillFactor
        let midOpacity = spec.fillOpacity * ScanStageMetrics.fillMidOpacityRatio
        let fillGradient = Gradient(stops: [
            .init(color: spec.color.opacity(spec.fillOpacity), location: 0),
            .init(color: spec.color.opacity(midOpacity), location: 0.5),
            .init(color: spec.color.opacity(spec.fillOpacity), location: 1),
        ])
        context.fill(
            fillPath,
            with: .linearGradient(
                fillGradient,
                startPoint: CGPoint(x: 0, y: midY - maxExtent),
                endPoint: CGPoint(x: 0, y: midY + maxExtent)
            )
        )

        strokeRibbon(in: &context, linePath: linePath, width: width, midY: midY, focusU: focusU, spec: spec)
    }

    func strokeRibbon(
        in context: inout GraphicsContext,
        linePath: Path,
        width: CGFloat,
        midY: CGFloat,
        focusU: Double?,
        spec: SilkSpec
    ) {
        let shading = GraphicsContext.Shading.linearGradient(
            focalStrokeGradient(for: spec, focusU: focusU),
            startPoint: CGPoint(x: 0, y: midY),
            endPoint: CGPoint(x: width, y: midY)
        )
        let strokeStyle = StrokeStyle(lineWidth: spec.lineWidth, lineCap: .round, lineJoin: .round)

        if spec.hasBloom {
            // 柔光底：一条更宽、更低透明度的同色描边，替代每帧离屏的 `.shadow` 滤镜。
            let bloomStyle = StrokeStyle(
                lineWidth: spec.lineWidth * ScanStageMetrics.bloomStrokeWidthScale,
                lineCap: .round,
                lineJoin: .round
            )
            context.stroke(
                linePath,
                with: .color(
                    spec.color.opacity(
                        ScanStageMetrics.coreGlowOpacity
                            * ScanStageMetrics.bloomStrokeOpacityScale)),
                style: bloomStyle
            )
        }
        context.stroke(linePath, with: shading, style: strokeStyle)

        if spec.hasSpecular, let focusU {
            let leftStop = max(0, focusU - ScanStageMetrics.focusSpread)
            let rightStop = min(1, focusU + ScanStageMetrics.focusSpread)
            let specularGradient = Gradient(stops: [
                .init(color: .clear, location: leftStop),
                .init(color: Theme.waterlineHighlight.opacity(ScanStageMetrics.specularOpacity), location: focusU),
                .init(color: .clear, location: rightStop),
            ])
            context.stroke(
                linePath,
                with: .linearGradient(
                    specularGradient, startPoint: CGPoint(x: 0, y: midY), endPoint: CGPoint(x: width, y: midY)),
                style: StrokeStyle(lineWidth: ScanStageMetrics.specularWidth, lineCap: .round)
            )
        }
    }

    func focalStrokeGradient(for spec: SilkSpec, focusU: Double?) -> Gradient {
        let edgeAlpha = spec.strokeOpacity * ScanStageMetrics.edgeFadeOpacity
        let peakAlpha = spec.strokeOpacity
        guard let focusU else {
            let inset = ScanStageMetrics.restingEdgeFadeInset
            return Gradient(stops: [
                .init(color: spec.color.opacity(edgeAlpha), location: 0),
                .init(color: spec.color.opacity(peakAlpha), location: inset),
                .init(color: spec.color.opacity(peakAlpha), location: 1 - inset),
                .init(color: spec.color.opacity(edgeAlpha), location: 1),
            ])
        }
        let leftStop = max(0, focusU - ScanStageMetrics.focusSpread)
        let rightStop = min(1, focusU + ScanStageMetrics.focusSpread)
        return Gradient(stops: [
            .init(color: spec.color.opacity(edgeAlpha), location: 0),
            .init(color: spec.color.opacity(edgeAlpha), location: leftStop),
            .init(color: spec.color.opacity(peakAlpha), location: focusU),
            .init(color: spec.color.opacity(edgeAlpha), location: rightStop),
            .init(color: spec.color.opacity(edgeAlpha), location: 1),
        ])
    }

    func ribbonY(
        u: Double,
        midY: CGFloat,
        elapsed: TimeInterval,
        focusU: Double?,
        spec: SilkSpec
    ) -> CGFloat {
        let edgeTaper = pow(max(0, sin(.pi * u)), ScanStageMetrics.edgeTaperPower)
        let focalEnergy: Double
        if let focusU {
            let distance = (u - focusU) / ScanStageMetrics.focusSpread
            focalEnergy =
                ScanStageMetrics.focusBaseEnergy
                + ScanStageMetrics.focusPeakEnergy * exp(-(distance * distance))
        } else {
            focalEnergy = 1.0
        }
        let baseAngle = u * spec.cycles * 2 * .pi - elapsed * spec.speed + spec.phase
        let secondaryAngle =
            u * spec.cycles * ScanStageMetrics.secondaryHarmonicRatio * 2 * .pi
            + elapsed * spec.speed * ScanStageMetrics.secondaryHarmonicSpeedRatio + spec.phase
        let wave =
            ScanStageMetrics.primaryHarmonicWeight * sin(baseAngle)
            + ScanStageMetrics.secondaryHarmonicWeight * sin(secondaryAngle)
        return midY + CGFloat(wave * edgeTaper * focalEnergy) * spec.amplitude
    }

    func drawCausticMotes(
        in context: inout GraphicsContext,
        size: CGSize,
        anchorY: CGFloat,
        elapsed: TimeInterval,
        focusU: Double
    ) {
        let count = max(1, ScanStageMetrics.moteCount)

        for index in 0..<count {
            let seed = Double(index)
            let phase = elapsed * ScanStageMetrics.moteSpeed + seed * ScanStageMetrics.moteGoldenAngle
            let driftU = sin(phase) * ScanStageMetrics.moteSpreadU
            let u = min(1, max(0, focusU + driftU))
            let proximity = 1 - min(1, abs(u - focusU) / ScanStageMetrics.moteSpreadU)
            let edgeFade = sin(.pi * u)
            let twinkle = (1 + sin(phase * ScanStageMetrics.moteTwinkleRate + seed)) / 2
            let opacity = ScanStageMetrics.moteMaxOpacity * proximity * edgeFade * twinkle
            guard opacity > ScanStageMetrics.moteVisibilityThreshold else { continue }

            let yOffset =
                CGFloat(cos(phase * ScanStageMetrics.moteDriftRate + seed * ScanStageMetrics.moteSeedRate))
                * ScanStageMetrics.moteSpreadY * CGFloat(proximity)
            let radius =
                ScanStageMetrics.moteMinRadius
                + (ScanStageMetrics.moteMaxRadius - ScanStageMetrics.moteMinRadius) * CGFloat(twinkle)
            context.fill(
                circlePath(center: CGPoint(x: size.width * u, y: anchorY + yOffset), radius: radius),
                with: .color(Theme.accent.opacity(opacity))
            )
        }
    }

    private func circlePath(center: CGPoint, radius: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
    }
}
