import SwiftUI

/// 可回收空间：整个界面唯一的大数字。
struct ReclaimableCard: View {
    /// 最近一次扫描的结果；还没扫描过时为 `nil`。
    let plan: ScanPlan?

    var body: some View {
        PanelSurface {
            VStack(alignment: .leading, spacing: Theme.spacing8) {
                MicroLabel(text: "可回收空间")
                Text(plan.map { DisplayFormat.byteCount($0.reclaimableBytes) } ?? "—")
                    .font(Theme.fontHero)
                    .monospacedDigit()
                    .foregroundStyle(Theme.accent)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(subtitle)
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

    private var subtitle: String {
        guard let plan else {
            return "点「开始扫描」看看这台 Mac 能清出多少空间"
        }
        // 扫描不完整时这个数字只是下界：必须明说，不能把它当成全量。
        if plan.isLowerBound {
            return "至少约 · 入选 \(plan.selected.count) 项 · \(plan.scan.unreadableDirs) 个目录不可读"
        }
        return "入选 \(plan.selected.count) 项 · 共 \(plan.findings.count) 个候选项"
    }
}
