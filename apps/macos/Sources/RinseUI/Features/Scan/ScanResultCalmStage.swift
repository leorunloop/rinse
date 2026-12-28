import RinseContract
import SwiftUI

/// 全部清理完成时的主视觉舞台：顶部陶瓷微雾 + 底部海盐青丝绸水波 + 液态玻璃对勾徽章与主角数字。
struct ScanResultCalmStage: View {
    private static let stageRadius: CGFloat = 20
    private static let orbSize: CGFloat = 58
    private static let compactOrbSize: CGFloat = 48

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

    let bytes: UInt64
    let itemCount: UInt64
    let isCompact: Bool

    var body: some View {
        let parts = DisplayFormat.byteParts(bytes)
        let countText = DisplayFormat.groupedCount(itemCount)

        ZStack {
            stageMist

            // 丝绸水波轻贴舞台底边铺开，与上方文字保持清晰景深、不遮挡正文。
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                CalmSilkWaveHorizon(isCompact: isCompact)
                    .frame(height: isCompact ? 68 : 96)
            }
            .allowsHitTesting(false)

            VStack(spacing: isCompact ? Theme.spacing12 : Theme.spacing16) {
                liquidGlassCheckOrb(size: isCompact ? Self.compactOrbSize : Self.orbSize)
                    .scaleEffect(appeared || reduceMotion ? 1 : 0.90)
                    .opacity(appeared || reduceMotion ? 1 : 0)

                VStack(spacing: Theme.spacing6) {
                    HStack(alignment: .firstTextBaseline, spacing: Theme.spacing6) {
                        Text(parts.value)
                            .font(isCompact ? Theme.fontScanHero : Theme.fontHero)
                            .tracking(Theme.trackingHero)
                            .foregroundStyle(Theme.textPrimary)
                            .monospacedDigit()

                        Text(parts.unit)
                            .font(Theme.fontHeroUnit)
                            .foregroundStyle(Theme.textSecondary)
                    }

                    Text("已将 \(countText) 项移入系统废纸篓 · 清空前随时可撤销")
                        .font(Theme.fontCaption)
                        .foregroundStyle(Theme.textSecondary)
                        .monospacedDigit()
                        .lineLimit(1)
                }
                .offset(y: appeared || reduceMotion ? 0 : 6)
                .opacity(appeared || reduceMotion ? 1 : 0)
            }
            .padding(.bottom, isCompact ? 26 : 44)
        }
        .cardChrome(fill: Theme.surface, cornerRadius: Self.stageRadius)
        .onAppear {
            guard !reduceMotion else {
                appeared = true
                return
            }
            withAnimation(Theme.gentleSpring) {
                appeared = true
            }
        }
    }

    private var stageMist: some View {
        let mistTint = colorScheme == .dark ? Theme.accent.opacity(0.08) : Theme.accent.opacity(0.045)
        return LinearGradient(
            colors: [.clear, .clear, mistTint],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    /// 液态磨砂玻璃对勾徽章：薄片光学折射晕 + 顶部镜面高光环 + 海盐青对勾。
    private func liquidGlassCheckOrb(size: CGFloat) -> some View {
        let isDark = colorScheme == .dark
        let outerGlow = Theme.accent.opacity(isDark ? 0.22 : 0.14)
        let glassTop = isDark ? Color.white.opacity(0.16) : Color.white.opacity(0.95)
        let glassBottom = isDark ? Theme.accent.opacity(0.14) : Theme.accent.opacity(0.10)
        let rimTop = isDark ? Color.white.opacity(0.32) : Color.white
        let rimBottom = Theme.accent.opacity(isDark ? 0.35 : 0.22)

        return ZStack {
            Circle()
                .fill(
                    RadialGradient(
                        colors: [outerGlow, .clear],
                        center: .center,
                        startRadius: size * 0.25,
                        endRadius: size * 0.85
                    )
                )
                .frame(width: size * 1.65, height: size * 1.65)

            Circle()
                .fill(
                    LinearGradient(
                        colors: [glassTop, glassBottom],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: size, height: size)
                .overlay {
                    Circle()
                        .strokeBorder(
                            LinearGradient(
                                colors: [rimTop, rimBottom],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: Theme.hairlineWidth
                        )
                }
                .shadow(color: Theme.accent.opacity(isDark ? 0.22 : 0.12), radius: 14, x: 0, y: 6)

            Image(systemName: "checkmark")
                .font(.system(size: size * 0.38, weight: .semibold))
                .foregroundStyle(Theme.accent)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// 舞台底部的海盐青丝绸水波：静止光学层次，零常驻刷新开销。
private struct CalmSilkWaveHorizon: View {
    private struct WaveLayer {
        let amplitude: CGFloat
        let compactAmplitude: CGFloat
        let frequency: Double
        let offset: Double
        let yRatio: CGFloat
        let fillOpacity: Double
        let strokeOpacity: Double
        let tint: Color
    }

    private static let sampleStep: CGFloat = 12
    private static let moteCount = 7
    private static let layers: [WaveLayer] = [
        WaveLayer(
            amplitude: 13, compactAmplitude: 9, frequency: 1.45, offset: 0.2,
            yRatio: 0.42, fillOpacity: 0.08, strokeOpacity: 0.16, tint: Theme.purgeableTint
        ),
        WaveLayer(
            amplitude: 15, compactAmplitude: 11, frequency: 1.85, offset: 1.9,
            yRatio: 0.56, fillOpacity: 0.11, strokeOpacity: 0.24, tint: Theme.accent
        ),
        WaveLayer(
            amplitude: 11, compactAmplitude: 8, frequency: 2.25, offset: 3.4,
            yRatio: 0.70, fillOpacity: 0.13, strokeOpacity: 0.32, tint: Theme.accent
        ),
    ]

    @Environment(\.colorScheme) private var colorScheme

    let isCompact: Bool

    var body: some View {
        let isDark = colorScheme == .dark
        let opacityScale = isDark ? 1.25 : 1.0

        Canvas { context, size in
            guard size.width > 0, size.height > 0 else { return }

            for layer in Self.layers {
                drawWaveLayer(layer, in: &context, size: size, opacityScale: opacityScale)
            }
            drawMotes(in: &context, size: size, isDark: isDark)
        }
    }

    private func drawWaveLayer(
        _ layer: WaveLayer,
        in context: inout GraphicsContext,
        size: CGSize,
        opacityScale: Double
    ) {
        let amp = isCompact ? layer.compactAmplitude : layer.amplitude
        let baseY = size.height * layer.yRatio
        let tint = layer.tint
        let fillOpacity = layer.fillOpacity * opacityScale
        let strokeOpacity = layer.strokeOpacity * opacityScale

        var points: [CGPoint] = []
        var x: CGFloat = 0
        while x < size.width {
            points.append(wavePoint(x: x, width: size.width, baseY: baseY, amp: amp, layer: layer))
            x += Self.sampleStep
        }
        points.append(wavePoint(x: size.width, width: size.width, baseY: baseY, amp: amp, layer: layer))

        let crest = Path.smoothLine(through: points)
        var ribbon = crest
        ribbon.addLine(to: CGPoint(x: size.width, y: size.height))
        ribbon.addLine(to: CGPoint(x: 0, y: size.height))
        ribbon.closeSubpath()

        context.fill(
            ribbon,
            with: .linearGradient(
                Gradient(colors: [tint.opacity(fillOpacity), tint.opacity(fillOpacity * 0.35)]),
                startPoint: CGPoint(x: 0, y: baseY - amp),
                endPoint: CGPoint(x: 0, y: size.height)
            )
        )
        context.stroke(
            crest,
            with: .color(tint.opacity(strokeOpacity)),
            style: StrokeStyle(lineWidth: Theme.hairlineWidth, lineCap: .round)
        )
    }

    private func wavePoint(
        x: CGFloat,
        width: CGFloat,
        baseY: CGFloat,
        amp: CGFloat,
        layer: WaveLayer
    ) -> CGPoint {
        let u = Double(x / width)
        let wave =
            sin(u * .pi * 2 * layer.frequency + layer.offset) * 0.72
            + sin(u * .pi * 2 * (layer.frequency * 1.62) - layer.offset * 0.65) * 0.28
        return CGPoint(x: x, y: baseY + CGFloat(wave) * amp)
    }

    private func drawMotes(in context: inout GraphicsContext, size: CGSize, isDark: Bool) {
        for idx in 0..<Self.moteCount {
            let seed = Double(idx)
            let u = ((seed * 0.147 + 0.08).truncatingRemainder(dividingBy: 0.84)) + 0.08
            let yRatio = 0.36 + 0.42 * (0.5 + 0.5 * sin(seed * 2.1))
            let twinkle = 0.25 + 0.55 * (0.5 + 0.5 * sin(seed * 1.7))
            let radius: CGFloat = (idx % 2 == 0) ? 1.8 : 1.3
            let center = CGPoint(x: size.width * CGFloat(u), y: size.height * CGFloat(yRatio))
            let rect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
            context.fill(
                Path(ellipseIn: rect),
                with: .color(Color.white.opacity(twinkle * (isDark ? 0.55 : 0.85)))
            )
        }
    }
}
