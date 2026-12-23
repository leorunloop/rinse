import Foundation
import RinseContract
import SwiftUI

/// 概览页顶部的后台扫描提醒；没有可操作摘要时不占空间。
struct PendingPlanBanner: View {
    let model: AppModel
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        if let plan = model.actionablePendingPlan {
            let shape = RoundedRectangle(cornerRadius: Theme.radiusSurface, style: .continuous)
            HStack(spacing: Theme.spacing12) {
                Image(systemName: "moon.stars")
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.accent)
                    .accessibilityHidden(true)
                Text(
                    "定时扫描发现约 \(DisplayFormat.byteCount(plan.reclaimableBytes)) 可清理（\(panelLabel(plan)) · \(relativeTime(plan.runAtUnix))）"
                )
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
                Spacer(minLength: Theme.spacing8)
                Button("去查看") {
                    Task { await model.reviewPendingPlan() }
                }
                .buttonStyle(TextButtonStyle(tint: Theme.accent))
                Button("忽略") {
                    Task { await model.dismissPendingPlan() }
                }
                .buttonStyle(TextButtonStyle())
            }
            .padding(.horizontal, Theme.spacing16)
            .padding(.vertical, Theme.spacing8)
            .background(Theme.surface)
            .clipShape(shape)
            .overlay(shape.strokeBorder(Theme.border(for: contrast), lineWidth: Theme.hairlineWidth))
            .padding(.horizontal, Theme.spacing16)
            .padding(.top, Theme.spacing16)
            .accessibilityElement(children: .contain)
        }
    }

    private func panelLabel(_ plan: PendingPlanSnapshot) -> String {
        switch plan.panel {
        case .auto, .unknown:
            resolvedLabel(plan.resolvedPanel).map { "智能 · \($0)" } ?? "智能"
        case .quick: "快洗"
        case .standard: "标准洗"
        case .heavy: "强力洗"
        case .delicate: "轻柔洗"
        }
    }

    private func resolvedLabel(_ name: String) -> String? {
        switch name {
        case "quick": "快洗"
        case "standard": "标准洗"
        case "heavy": "强力洗"
        case "delicate": "轻柔洗"
        default: nil
        }
    }

    private func relativeTime(_ unix: UInt64) -> String {
        let now = UInt64(Date().timeIntervalSince1970)
        guard now > unix else { return "刚刚" }
        let minutes = (now - unix) / 60
        if minutes < 1 { return "刚刚" }
        if minutes < 60 { return "\(minutes) 分钟前" }
        let hours = minutes / 60
        if hours < 24 { return "\(hours) 小时前" }
        return "\(hours / 24) 天前"
    }
}
