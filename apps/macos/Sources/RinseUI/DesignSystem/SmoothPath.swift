import SwiftUI

extension Path {
    /// 按给定折点构造中点二次贝塞尔平滑曲线路径，避免过冲失真。
    static func smoothLine(through points: [CGPoint]) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        if points.count == 2 {
            path.addLine(to: points[1])
            return path
        }
        for index in 1..<points.count {
            let previous = points[index - 1]
            let current = points[index]
            let mid = CGPoint(x: (previous.x + current.x) / 2, y: (previous.y + current.y) / 2)
            if index == 1 {
                path.addLine(to: mid)
            } else {
                path.addQuadCurve(to: mid, control: previous)
            }
        }
        if let last = points.last {
            path.addLine(to: last)
        }
        return path
    }
}
