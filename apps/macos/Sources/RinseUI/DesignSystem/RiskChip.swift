import RinseContract
import SwiftUI

/// 风险徽标：四档风险（安全绿 / 谨慎琥珀橙 / 高风险朱红 / 未知中性灰）均呈带浅底色与微描边的标签。
struct RiskChip: View {
    /// 徽标的固定列宽，容得下带左右内边距的「高风险」；结果表头与列表行借此居中对齐。
    nonisolated static let width: CGFloat = 54

    @Environment(\.colorSchemeContrast) private var contrast
    @ObserveInjection private var inject

    let risk: Risk

    private var tint: Color {
        switch risk {
        case .safe: Theme.safe
        case .caution: Theme.caution
        case .high: Theme.danger
        case .unknown: Theme.textTertiary(for: contrast)
        }
    }

    private var backgroundFill: Color {
        switch risk {
        case .safe, .caution, .high:
            tint.opacity(Theme.tintFillOpacity)
        case .unknown:
            Theme.surfaceRaised
        }
    }

    private var borderStroke: Color {
        switch risk {
        case .safe, .caution, .high:
            tint.opacity(contrast == .increased ? 1 : Theme.tintBorderOpacity)
        case .unknown:
            Theme.border(for: contrast)
        }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous)

        Text(risk.label)
            .font(Theme.fontMicro)
            .foregroundStyle(tint)
            .lineLimit(1)
            .padding(.horizontal, Theme.spacing8)
            .padding(.vertical, Theme.spacing2)
            .background(backgroundFill)
            .clipShape(shape)
            .overlay(shape.strokeBorder(borderStroke, lineWidth: Theme.hairlineWidth))
            .frame(width: Self.width)
            .enableInjection()
    }
}
