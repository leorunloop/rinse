import SwiftUI

/// 扫描域元数据，供下方 3×2 Bento 卡片与连续水线舞台共用。
struct ScanDomainDescriptor: Identifiable {
    let index: Int
    let icon: String
    let title: String
    let scope: String
    let isMonospaceScope: Bool

    var id: Int { index }
}

/// 扫描中开放式水线丝绸光谱舞台：无框悬浮于 A 纸背景上，以 120Hz 多层海盐青流动丝绸波形与峰顶光珠呼应下方扫描域。
struct ScanFluidHorizonView: View {
    static let coreCrestSpec = SilkSpec(
        color: Theme.accent,
        wave: ScanStageMetrics.coreCrestWave,
        hasBloom: true,
        hasSpecular: true
    )

    static let silkLayers: [SilkSpec] = [
        SilkSpec(color: Theme.purgeableTint, wave: ScanStageMetrics.veilWave),
        SilkSpec(color: Theme.purgeableTint, wave: ScanStageMetrics.counterFoldWave),
        SilkSpec(color: Theme.accent, wave: ScanStageMetrics.midTideWave),
        coreCrestSpec,
    ]

    static let restingSilkLayers: [SilkSpec] = silkLayers.prefix(3).map {
        $0.resting(
            amplitudeScale: ScanStageMetrics.restingAmplitudeScale,
            opacityScale: ScanStageMetrics.restingOpacityScale
        )
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    /// 非空时进入 120Hz 扫描巡检态；为 `nil` 时呈现「静水待发」的纯静态水线。
    let startedAt: Date?

    var body: some View {
        Group {
            if let startedAt {
                if reduceMotion {
                    Canvas { context, size in
                        drawStage(
                            in: &context,
                            size: size,
                            elapsed: 0,
                            focusU: ScanStageMetrics.staticFocusU,
                            yShift: 0,
                            animated: false,
                            contrast: contrast
                        )
                    }
                } else {
                    TimelineView(.animation) { timeline in
                        let elapsed = max(0, timeline.date.timeIntervalSince(startedAt))
                        let focal = ScanFocusTimeline.focus(at: elapsed)
                        Canvas { context, size in
                            drawStage(
                                in: &context,
                                size: size,
                                elapsed: elapsed,
                                focusU: focal.u,
                                yShift: focal.yShift,
                                animated: true,
                                contrast: contrast
                            )
                        }
                    }
                }
            } else {
                Canvas { context, size in
                    drawRestingStage(in: &context, size: size, contrast: contrast)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .frame(minHeight: ScanStageMetrics.horizonMinHeight, maxHeight: ScanStageMetrics.horizonMaxHeight)
        .accessibilityHidden(true)
    }
}
