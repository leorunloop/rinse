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
