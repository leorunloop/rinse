import SwiftUI

/// 扫描域 Bento 卡片：一体纯白陶瓷器物表面、紧密图标标题锁组、激活微抬柔光与底部嵌入式 120Hz 微型水线轨道。
struct ScanDomainCard: View {
    @Environment(\.colorSchemeContrast) private var contrast

    let domain: ScanDomainDescriptor
    let startedAt: Date
    let isActive: Bool
    let hasAppeared: Bool
    let reduceMotion: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous)
        let highlightActive = isActive && !reduceMotion
        let shown = hasAppeared || reduceMotion

        TimelineView(.animation(paused: !highlightActive || reduceMotion)) { timeline in
            let elapsed = timeline.date.timeIntervalSince(startedAt)
            let sweep = sweepState(for: elapsed)

            cardContent(
                highlighted: highlightActive,
                elapsed: elapsed,
                sweepU: sweep.position,
                sweepStrength: sweep.strength,
                shape: shape
            )
        }
        .opacity(shown ? 1 : 0)
        .scaleEffect(shown ? (highlightActive ? ScanStageMetrics.activeScale : 1) : ScanStageMetrics.entranceScale)
        .offset(y: shown ? (highlightActive ? ScanStageMetrics.activeLiftY : 0) : ScanStageMetrics.entranceOffsetY)
        .animation(
            reduceMotion ? nil : Theme.gentleSpring.delay(Double(domain.index) * ScanStageMetrics.entranceStagger),
            value: shown
        )
        .animation(reduceMotion ? nil : ScanStageMetrics.cardAnimation, value: highlightActive)
    }

    private func cardContent(
        highlighted: Bool,
        elapsed: TimeInterval,
        sweepU: Double,
        sweepStrength: Double,
        shape: RoundedRectangle
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            upperLockup(highlighted: highlighted, elapsed: elapsed)

            Spacer(minLength: Theme.spacing16)

            CardOpticalTrackView(
                isActive: highlighted,
                elapsed: elapsed,
                sweepU: sweepU,
                sweepStrength: sweepStrength,
                reduceMotion: reduceMotion
            )
        }
        .padding(.horizontal, Theme.spacing20)
        .padding(.top, Theme.spacing24)
        .padding(.bottom, Theme.spacing20)
        .frame(
            maxWidth: .infinity,
            minHeight: ScanStageMetrics.cardMinHeight,
            maxHeight: ScanStageMetrics.cardMaxHeight,
            alignment: .leading
        )
        .background(cardSurface(highlighted: highlighted, sweepU: sweepU, sweepStrength: sweepStrength))
        .clipShape(shape)
        .overlay(
            shape.strokeBorder(
                highlighted
                    ? Theme.accent.opacity(ScanStageMetrics.highlightBorderOpacity)
                    : Theme.cardBorder(for: contrast, isHovered: false),
                lineWidth: highlighted ? ScanStageMetrics.activeBorderWidth : Theme.hairlineWidth
            )
        )
        .shadow(
            color: highlighted
                ? Theme.accent.opacity(ScanStageMetrics.activeGlowOpacity)
                : Theme.cardShadow,
            radius: highlighted ? ScanStageMetrics.activeGlowRadius : Theme.cardShadowRadius,
            x: 0,
            y: Theme.cardShadowY
        )
    }

    private func cardSurface(highlighted: Bool, sweepU: Double, sweepStrength: Double) -> some View {
        let half = ScanStageMetrics.sweepBandHalfWidth
        return ZStack {
            Theme.surface

            RadialGradient(
                colors: [
                    Theme.accentSubtle.opacity(highlighted ? ScanStageMetrics.ambientAuraOpacity : 0),
                    .clear,
                ],
                center: .topLeading,
                startRadius: 0,
                endRadius: ScanStageMetrics.ambientAuraRadius
            )

            LinearGradient(
                stops: [
                    .init(color: .clear, location: max(0, sweepU - half)),
                    .init(
                        color: Theme.purgeableTint.opacity(ScanStageMetrics.surfaceSheenOpacity * sweepStrength),
                        location: min(1, max(0, sweepU))
                    ),
                    .init(color: .clear, location: min(1, sweepU + half)),
                ],
                startPoint: .leading,
                endPoint: .trailing
            )
            .opacity(highlighted ? 1 : 0)
            .animation(reduceMotion ? nil : ScanStageMetrics.cardAnimation, value: highlighted)
        }
    }

    private func upperLockup(highlighted: Bool, elapsed: TimeInterval) -> some View {
        HStack(alignment: .center, spacing: Theme.spacing12) {
            iconMedallion(highlighted: highlighted)

            VStack(alignment: .leading, spacing: Theme.spacing4) {
                Text(domain.title)
                    .font(Theme.fontCardTitle)
                    .foregroundStyle(highlighted || reduceMotion ? Theme.textPrimary : Theme.textSecondary)
                    .lineLimit(1)

                Text(domain.scope)
                    .font(domain.isMonospaceScope ? Theme.fontMicroMono : Theme.fontMicro)
                    .foregroundStyle(highlighted ? Theme.textSecondary : Theme.textTertiary(for: contrast))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: Theme.spacing8)

            OpticalSpectrumMeter(isActive: highlighted, elapsed: elapsed, reduceMotion: reduceMotion)
        }
    }

    private func iconMedallion(highlighted: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.radiusSurface, style: .continuous)

        return Image(systemName: domain.icon)
            .font(Theme.fontCardIcon)
            .foregroundStyle(
                highlighted ? Theme.onAccent : (reduceMotion ? Theme.accent : Theme.textSecondary)
            )
            .frame(width: ScanStageMetrics.iconBoxSize, height: ScanStageMetrics.iconBoxSize)
            .background(iconBackground(highlighted: highlighted))
            .clipShape(shape)
            .overlay(
                shape.strokeBorder(
                    highlighted
                        ? Theme.waterlineHighlight.opacity(ScanStageMetrics.iconTopHighlightOpacity)
                        : (reduceMotion
                            ? Theme.accent.opacity(ScanStageMetrics.iconHighlightStrokeOpacity)
                            : Theme.border(for: contrast).opacity(ScanStageMetrics.iconBgOpacity)),
                    lineWidth: Theme.hairlineWidth
                )
            )
            .scaleEffect(highlighted ? ScanStageMetrics.activeIconScale : 1)
    }

    @ViewBuilder
    private func iconBackground(highlighted: Bool) -> some View {
        if highlighted {
            LinearGradient(
                colors: [Theme.accent, Theme.accent.opacity(Theme.buttonGradientTopOpacity)],
                startPoint: .top,
                endPoint: .bottom
            )
        } else {
            LinearGradient(
                colors: reduceMotion
                    ? [Theme.accentSubtle, Theme.surface]
                    : [Theme.paperSurface.opacity(ScanStageMetrics.iconBgOpacity), Theme.surface],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }

    private func sweepState(for elapsed: TimeInterval) -> (position: Double, strength: Double) {
        let stepPhase = max(0, elapsed) / ScanStageMetrics.stepDuration
        let nearestStep = floor(stepPhase + 0.5)
        let raw = min(1, max(0, stepPhase - nearestStep + 0.5))
        let isBottomRow = domain.index >= ScanStageMetrics.gridColumns
        let position = isBottomRow ? (1 - raw) : raw
        return (position, sin(.pi * raw))
    }
}
