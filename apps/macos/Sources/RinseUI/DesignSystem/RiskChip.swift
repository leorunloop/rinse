import RinseContract
import SwiftUI

/// 风险徽标：结果表里唯一使用语义色的地方。
struct RiskChip: View {
    /// 徽标的固定宽度，容得下最长的「高风险」；结果表的表头用同一个值对齐。
    nonisolated static let width: CGFloat = 56

    let risk: Risk

    private var tint: Color {
        switch risk {
        // 「安全」用中性色：强调色留给主操作，不被每一行稀释。
        case .safe: return Theme.textSecondary
        case .caution: return Theme.caution
        case .high: return Theme.danger
        case .unknown: return Theme.textTertiary
        }
    }

    var body: some View {
        Text(risk.label)
            .font(Theme.fontCaption)
            .foregroundStyle(tint)
            .padding(.horizontal, Theme.spacing8)
            .padding(.vertical, Theme.spacing2)
            .background(tint.opacity(Theme.tintFillOpacity))
            .clipShape(RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous))
            .frame(width: Self.width)
    }
}
