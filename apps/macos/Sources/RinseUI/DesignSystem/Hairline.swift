import SwiftUI

/// 一根发丝线分隔。
struct Hairline: View {
    @Environment(\.colorSchemeContrast) private var contrast

    var axis: Axis = .horizontal
    var color: Color?

    var body: some View {
        let resolvedColor = color ?? Theme.border(for: contrast)
        switch axis {
        case .horizontal: Rectangle().fill(resolvedColor).frame(height: Theme.hairlineWidth)
        case .vertical: Rectangle().fill(resolvedColor).frame(width: Theme.hairlineWidth)
        }
    }
}
