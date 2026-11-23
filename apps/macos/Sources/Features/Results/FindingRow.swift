import SwiftUI

/// 结果表各列的宽度：表头与每一行共用，改一处即可。
enum FindingColumn {
    static let size: CGFloat = 104
    static let kind: CGFloat = 56
    static let risk: CGFloat = RiskChip.width
    static let age: CGFloat = 64
}

/// 候选项表格里的一行。
struct FindingRow: View {
    let finding: Finding
    /// 这一项是否入选了当前面板的计划。
    let isSelected: Bool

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

            Text(shortPath)
                .font(Theme.fontBody)
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(finding.path)

            Spacer(minLength: Theme.spacing8)

            Text(finding.kind.label)
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textTertiary)
                .frame(width: FindingColumn.kind, alignment: .leading)
            RiskChip(risk: finding.risk)
            Text(DisplayFormat.age(days: finding.ageDays))
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textSecondary)
                .frame(width: FindingColumn.age, alignment: .trailing)
        }
        .padding(.vertical, Theme.spacing8)
        .overlay(alignment: .bottom) {
            Hairline(color: Theme.border.opacity(0.55))
        }
    }

    /// 去掉 home 与 `Library/` 前缀，只显示有信息量的部分（完整路径在悬停提示里）。
    private var shortPath: String {
        let homePrefix = NSHomeDirectory() + "/"
        guard finding.path.hasPrefix(homePrefix) else { return finding.path }
        let relative = finding.path.dropFirst(homePrefix.count)
        let libraryPrefix = "Library/"
        return String(relative.hasPrefix(libraryPrefix) ? relative.dropFirst(libraryPrefix.count) : relative)
    }
}
