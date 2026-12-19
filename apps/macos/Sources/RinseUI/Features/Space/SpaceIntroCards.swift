import RinseContract
import SwiftUI

/// 直达视角的点击目标。
enum SpacePerspectiveTarget: Equatable {
    /// 发起一次扫描并落到某个视角。
    case scan(SpaceViewModel.Mode)
    /// 打开本地快照弹窗。
    case snapshots
}

/// 初始入口下段的一张视角行。
struct SpacePerspectiveItem: Identifiable, Equatable {
    let id: String
    let title: String
    let detail: String
    let symbol: String
    let target: SpacePerspectiveTarget
}

/// 中段浮卡：一组常用目录，无行间分割线，采用纯留白与内缩圆角悬停底块。
struct SpaceIntroDirectoryCard: View {
    let group: SpaceQuickDirectoryGroup
    let itemCounts: [String: Int]
    let hoveredDirectoryID: String?
    let onHoverChanged: (String, Bool) -> Void
    let onSelect: (SpaceQuickDirectory) -> Void

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        OverviewBentoCard(padding: Theme.spacing8) {
            VStack(alignment: .leading, spacing: Theme.spacing12) {
                Text(group.title)
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                    .padding(.horizontal, Theme.spacing8)
                    .padding(.top, Theme.spacing8)
                VStack(spacing: Theme.spacing4) {
                    ForEach(group.directories) { directory in
                        SpaceIntroDirectoryRow(
                            directory: directory,
                            itemCount: itemCounts[directory.path],
                            isHovered: hoveredDirectoryID == directory.id,
                            onHoverChanged: { onHoverChanged(directory.id, $0) },
                            action: { onSelect(directory) }
                        )
                    }
                }
            }
            .padding(.bottom, Theme.spacing4)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct SpaceIntroDirectoryRow: View {
    let directory: SpaceQuickDirectory
    let itemCount: Int?
    let isHovered: Bool
    let onHoverChanged: (Bool) -> Void
    let action: () -> Void

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.spacing12) {
                RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous)
                    .fill(Theme.accentSubtle)
                    .frame(width: Theme.spaceQuickIconSize, height: Theme.spaceQuickIconSize)
                    .overlay {
                        Image(systemName: directory.symbol)
                            .font(Theme.fontCardIcon)
                            .foregroundStyle(Theme.accent)
                    }
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Theme.spacing2) {
                    Text(directory.title)
                        .font(Theme.fontCardTitle)
                        .foregroundStyle(Theme.textPrimary)
                    Text(directory.displayPath)
                        .font(Theme.fontMicroMono)
                        .foregroundStyle(Theme.textTertiary(for: contrast))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: Theme.spacing8)
                Text(countLabel)
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                    .monospacedDigit()
                    .opacity(itemCount == nil ? 0 : 1)
            }
            .padding(.horizontal, Theme.spacing8)
            .padding(.vertical, Theme.spacing8)
            .contentShape(Rectangle())
            .background(rowBackground)
        }
        .buttonStyle(.plain)
        .onReliableHover(perform: onHoverChanged)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("扫描\(directory.title)目录：\(directory.displayPath)")
    }

    private var countLabel: String {
        guard let itemCount else { return "" }
        guard itemCount > 0 else { return "空" }
        return "\(DisplayFormat.groupedCount(UInt64(itemCount))) 项"
    }

    private var rowBackground: some View {
        RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous)
            .fill(isHovered ? Theme.surfaceSubtle : Color.clear)
    }
}

/// 下段浮卡：一张视角分组，无行间分割线，采用纯留白与内缩圆角悬停底块。
struct SpaceIntroPerspectiveCard: View {
    let title: String
    let items: [SpacePerspectiveItem]
    let hoveredItemID: String?
    let onHoverChanged: (String, Bool) -> Void
    let onSelect: (SpacePerspectiveItem) -> Void

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        OverviewBentoCard(padding: Theme.spacing8) {
            VStack(alignment: .leading, spacing: Theme.spacing12) {
                Text(title)
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                    .padding(.horizontal, Theme.spacing8)
                    .padding(.top, Theme.spacing8)
                VStack(spacing: Theme.spacing6) {
                    ForEach(items) { item in
                        SpaceIntroPerspectiveRow(
                            item: item,
                            isHovered: hoveredItemID == item.id,
                            onHoverChanged: { onHoverChanged(item.id, $0) },
                            action: { onSelect(item) }
                        )
                    }
                }
            }
            .padding(.bottom, Theme.spacing4)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct SpaceIntroPerspectiveRow: View {
    let item: SpacePerspectiveItem
    let isHovered: Bool
    let onHoverChanged: (Bool) -> Void
    let action: () -> Void

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.spacing8) {
                Image(systemName: item.symbol)
                    .font(Theme.fontCardIcon)
                    .foregroundStyle(isHovered ? Theme.accent : Theme.textSecondary)
                    .frame(width: Theme.spacing20)
                    .accessibilityHidden(true)
                Text(item.title)
                    .font(Theme.fontBodyMedium)
                    .foregroundStyle(Theme.textPrimary)
                Spacer(minLength: Theme.spacing8)
                Text(item.detail)
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                    .monospacedDigit()
                Image(systemName: "chevron.right")
                    .font(Theme.fontMicro)
                    .foregroundStyle(contrast == .increased ? Theme.textTertiary(for: contrast) : Theme.tick)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, Theme.spacing8)
            .padding(.vertical, Theme.spacing8)
            .contentShape(Rectangle())
            .background(rowBackground)
        }
        .buttonStyle(.plain)
        .onReliableHover(perform: onHoverChanged)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(item.title)：\(item.detail)")
    }

    private var rowBackground: some View {
        RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous)
            .fill(isHovered ? Theme.surfaceSubtle : Color.clear)
    }
}
