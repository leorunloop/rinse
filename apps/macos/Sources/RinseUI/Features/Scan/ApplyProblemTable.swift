import RinseContract
import SwiftUI

/// 未移出/未恢复条目的表格：短路径一列、短标签一列，完整路径与原因收进悬停提示。
///
/// 成功页与撤销明细共用这一张表；外框与 `ScanResultsView.detailCard` 同一套陶瓷浮卡质感。
struct ApplyProblemTable: View {
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var hoveredRowID: String?

    let rows: [ApplyProblemRow]
    let labelHeader: String
    /// 扫描根；提供时路径列显示短路径（如 `Caches/Google`），完整路径进悬停提示。
    var home = ""
    /// 左栏表头，如「未移出路径」。
    var title = "未移出路径"

    var body: some View {
        VStack(spacing: 0) {
            header

            Hairline(color: Theme.borderSubtle)

            ScrollView(.vertical) {
                LazyVStack(spacing: 0) {
                    ForEach(rows) { row in
                        if row.id != rows.first?.id {
                            Hairline(color: Theme.borderSubtle)
                        }
                        ProblemRowView(
                            row: row,
                            home: home,
                            isHovered: hoveredRowID == row.id,
                            onHoverChanged: { hovering in
                                if hovering {
                                    hoveredRowID = row.id
                                } else if hoveredRowID == row.id {
                                    hoveredRowID = nil
                                }
                            }
                        )
                    }
                }
            }
            .scrollIndicators(.automatic)
            .onReliableHover { inside in
                if !inside { hoveredRowID = nil }
            }
        }
        .background(Theme.surface)
        .clipShape(RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous)
                .strokeBorder(Theme.cardBorder(for: contrast, isHovered: false), lineWidth: Theme.hairlineWidth)
        )
        .shadow(
            color: Theme.cardShadow,
            radius: Theme.cardShadowRadius,
            x: 0,
            y: Theme.cardShadowY
        )
    }

    /// 表头把「这批是什么、有几条」与右栏说明放在同一行，不再额外占页脚。
    private var header: some View {
        HStack(spacing: Theme.spacing6) {
            Text(title)
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textPrimary)

            Text("· 共 \(rows.count) 项")
                .font(Theme.fontMicro)
                .foregroundStyle(Theme.textTertiary(for: contrast))
                .monospacedDigit()

            Spacer(minLength: Theme.spacing8)

            Text(labelHeader)
                .font(Theme.fontMicro)
                .foregroundStyle(Theme.textTertiary(for: contrast))
        }
        .padding(.horizontal, Theme.spacing20)
        .frame(height: Metrics.headerHeight)
        .background(Theme.surfaceSubtle)
    }
}

/// 明细里的一行：悬停时整行泛起浅纸色，帮助横向对齐长路径与右栏标签。
private struct ProblemRowView: View {
    @Environment(\.colorSchemeContrast) private var contrast

    let row: ApplyProblemRow
    let home: String
    let isHovered: Bool
    let onHoverChanged: (Bool) -> Void

    var body: some View {
        HStack(spacing: Theme.spacing16) {
            Text(shortPath)
                .font(Theme.fontCaptionMono)
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)

            Text(row.label)
                .font(Theme.fontMicro)
                .foregroundStyle(row.isBlocking ? Theme.textSecondary : Theme.textTertiary(for: contrast))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(width: Metrics.labelWidth, alignment: .trailing)
        }
        .padding(.horizontal, Theme.spacing20)
        .frame(height: Metrics.rowHeight)
        .background(isHovered ? Theme.surfaceRaised : Theme.surface)
        .onReliableHover(perform: onHoverChanged)
        .help("\(row.path)\n\(row.detail)")
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(row.path)：\(row.label)")
    }

    /// 去掉扫描根与 `Library/` 前缀，只保留有信息量的路径；完整路径在悬停提示里。
    private var shortPath: String {
        home.isEmpty ? row.path : DisplayFormat.shortPath(row.path, home: home)
    }
}

/// 表格自身的版面尺寸只在这里出现。
private enum Metrics {
    static let headerHeight: CGFloat = 36
    static let rowHeight: CGFloat = 36
    static let labelWidth: CGFloat = 280
}
