import SwiftUI

/// 一根发丝线分隔。
struct Hairline: View {
    var axis: Axis = .horizontal
    var color: Color = Theme.border

    var body: some View {
        switch axis {
        case .horizontal: Rectangle().fill(color).frame(height: Theme.hairlineWidth)
        case .vertical: Rectangle().fill(color).frame(width: Theme.hairlineWidth)
        }
    }
}
