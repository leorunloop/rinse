import SwiftUI

struct SilkSpec {
    let color: Color
    let amplitude: CGFloat
    let cycles: Double
    let speed: Double
    let phase: Double
    let lineWidth: CGFloat
    let fillOpacity: Double
    let strokeOpacity: Double
    let hasBloom: Bool
    let hasSpecular: Bool

    /// 派生静止待命态的柔缓丝绸参数：压平振幅与不透明度，去掉高光与光晕。
    func resting(amplitudeScale: CGFloat, opacityScale: Double) -> SilkSpec {
        SilkSpec(
            color: color,
            amplitude: amplitude * amplitudeScale,
            cycles: cycles,
            speed: 0,
            phase: phase,
            lineWidth: lineWidth,
            fillOpacity: fillOpacity * opacityScale,
            strokeOpacity: strokeOpacity * opacityScale,
            hasBloom: false,
            hasSpecular: false
        )
    }
}

extension SilkSpec {
    init(color: Color, wave: ScanStageMetrics.SilkWave, hasBloom: Bool = false, hasSpecular: Bool = false) {
        self.color = color
        self.amplitude = wave.amplitude
        self.cycles = wave.cycles
        self.speed = wave.speed
        self.phase = wave.phase
        self.lineWidth = wave.lineWidth
        self.fillOpacity = wave.fillOpacity
        self.strokeOpacity = wave.strokeOpacity
        self.hasBloom = hasBloom
        self.hasSpecular = hasSpecular
    }
}
