import SwiftUI

/// 扫描页蛇形巡检的单一时间源。
///
/// 上方丝绸光珠（`ScanFluidHorizonView`）与下方 3×2 Bento 卡片高亮（`ScanProgressView`）
/// 必须严格同源：两边都从这里取顺序与相位，任何一边以后调参都不会造成相位漂移。
///
/// 巡检按「上行左→中→右，下行右→中→左」蛇形推进，回来时再反向，形成闭环，
/// 因此光珠在两行之间往返时不会跳变。
enum ScanFocusTimeline {
    /// 蛇形巡检顺序：值为 `ScanDomainDescriptor.index`。
    static let snakeOrder = [0, 1, 2, 5, 4, 3]

    /// 三列的水平锚点（0…1），按蛇形顺序排列。
    static let columnAnchorsU: [Double] = [1.0 / 6.0, 0.50, 5.0 / 6.0, 5.0 / 6.0, 0.50, 1.0 / 6.0]

    /// 每步所处的行（-1 为上行，1 为下行），按蛇形顺序排列。
    static let rowWeightsY: [Double] = [-1, -1, -1, 1, 1, 1]

    /// 当前巡检步的序号（0..<6），按「就近取整」吸附到步边界，与卡片高亮切换同拍。
    static func stepIndex(at elapsed: TimeInterval) -> Int {
        let phase = phase(at: elapsed)
        let count = snakeOrder.count
        let nearest = Int(floor(phase + 0.5))
        return ((nearest % count) + count) % count
    }

    /// 当前巡检对应的扫描域序号（供卡片高亮直接使用）。
    static func domainIndex(at elapsed: TimeInterval) -> Int {
        snakeOrder[stepIndex(at: elapsed)]
    }

    /// 距离下一个步边界还有多久（秒），供巡检循环决定睡眠时长。
    static func secondsUntilNextStep(at elapsed: TimeInterval) -> TimeInterval {
        let phase = phase(at: elapsed)
        let nextBoundary = floor(phase + 0.5) + 0.5
        let remainingPhase = max(0.05, nextBoundary - phase)
        return remainingPhase * ScanStageMetrics.stepDuration
    }

    /// 光珠的连续焦点：在蛇形顺序的两个相邻锚点之间缓动穿行。
    ///
    /// `u` 是水平位置（0…1），`yShift` 是纵向微移（上行/下行之间的呼吸）。
    static func focus(at elapsed: TimeInterval) -> (u: Double, yShift: CGFloat) {
        let count = columnAnchorsU.count
        guard count >= 2, rowWeightsY.count == count else {
            return (ScanStageMetrics.staticFocusU, 0)
        }

        let phase = phase(at: elapsed)
        let index = ((Int(floor(phase)) % count) + count) % count
        let nextIndex = (index + 1) % count
        let fraction = phase - floor(phase)
        let eased = (1 - cos(.pi * fraction)) / 2

        var u = columnAnchorsU[index] * (1 - eased) + columnAnchorsU[nextIndex] * eased

        // 在上下行转折处（第 2、5 个锚点）额外摆一下，光珠不会在拐角处僵直停顿。
        if index == 2 {
            u += sin(.pi * fraction) * ScanStageMetrics.turnaroundSwingU
        } else if index == 5 {
            u -= sin(.pi * fraction) * ScanStageMetrics.turnaroundSwingU
        }

        let rowStart = rowWeightsY[index]
        let rowEnd = rowWeightsY[nextIndex]
        let yShift = CGFloat(rowStart * (1 - eased) + rowEnd * eased) * ScanStageMetrics.rowDeltaY
        return (u, yShift)
    }

    /// 把经过时间换算成「蛇形步数」相位；起点固定在第一次扫描的最开头。
    private static func phase(at elapsed: TimeInterval) -> Double {
        let clamped = max(0, elapsed)
        return (clamped / ScanStageMetrics.cycleDuration) * Double(snakeOrder.count)
    }
}
