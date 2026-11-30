import RinseContract
import SwiftUI

/// 结果表各列的宽度：表头与每一行共用，改一处即可。
enum FindingColumn {
    static let size: CGFloat = 104
    /// 容得下最长的类型名「Xcode 派生数据」。
    static let kind: CGFloat = 96
    static let risk: CGFloat = RiskChip.width
    static let age: CGFloat = 64
}

/// 候选项表格里的一行。
struct FindingRow: View {
    let finding: Finding
    /// 这一项是否入选了当前档位的计划。
    let isSelected: Bool
    /// 这次扫描的根，用来把路径写短。
    let home: String

    var body: some View {
        HStack(spacing: Theme.spacing12) {
            // 圆点固定在列的左缘、数字靠右对齐：各行的圆点与小数点才能分别对齐。
            HStack(spacing: Theme.spacing8) {
                StatusDot(color: isSelected ? Theme.accent : .clear)
                    .accessibilityLabel(isSelected ? "已入选" : "未入选")
                Text(DisplayFormat.byteCount(finding.bytes))
                    .font(Theme.fontTableNumber)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .frame(width: FindingColumn.size)

            // 只显示有信息量的部分；完整路径在悬停提示里。
            Text(DisplayFormat.shortPath(finding.path, home: home))
                .font(Theme.fontBody)
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(finding.path)

            Spacer(minLength: Theme.spacing8)

            Text(finding.kind.label)
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textTertiary)
                .lineLimit(1)
                .frame(width: FindingColumn.kind, alignment: .leading)
            RiskChip(risk: finding.risk)
            Text(DisplayFormat.age(days: finding.ageDays))
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textSecondary)
                .frame(width: FindingColumn.age, alignment: .trailing)
        }
        .padding(.vertical, Theme.spacing8)
        .overlay(alignment: .bottom) {
            Hairline(color: Theme.borderSubtle)
        }
    }
}
