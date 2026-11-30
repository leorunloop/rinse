import RinseContract
import SwiftUI

/// 可回收空间：整个界面唯一的大数字。
struct ReclaimableCard: View {
    /// 数字太长时允许缩到原字号的这个比例，再长才截断。
    private static let minimumHeroScale = 0.7

    /// 最近一次扫描的计划；还没扫描过时为 `nil`。
    let plan: Plan?

    var body: some View {
        PanelSurface {
            VStack(alignment: .leading, spacing: Theme.spacing8) {
                MicroLabel(text: "可回收空间")
                Text(plan.map { DisplayFormat.byteCount($0.reclaimableBytes) } ?? DisplayFormat.unavailable)
                    .font(Theme.fontHero)
                    .monospacedDigit()
                    .foregroundStyle(Theme.accent)
                    .lineLimit(1)
                    .minimumScaleFactor(Self.minimumHeroScale)
                Text(plan?.reclaimableCaption ?? "点「开始扫描」看看这台 Mac 能清出多少空间")
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textTertiary)
                if let reason = plan?.dispatch.reasons.first {
                    Text(reason)
                        .font(Theme.fontBody)
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, Theme.spacing4)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
