import SwiftUI

/// 状态圆点。
struct StatusDot: View {
    /// 行内标记用的直径。
    static let compactDiameter: CGFloat = 5
    /// 徽标里用的直径：旁边的字更大，圆点跟着大一号。
    static let badgeDiameter: CGFloat = 6

    let color: Color
    var diameter: CGFloat = StatusDot.compactDiameter

    var body: some View {
        Circle().fill(color).frame(width: diameter, height: diameter)
    }
}
