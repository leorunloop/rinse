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

/// 中段浮卡：一组常用目录，内部两行可点击目录，行间极细发丝线。
struct SpaceIntroDirectoryCard: View {
    let group: SpaceQuickDirectoryGroup
    let itemCounts: [String: Int]
    let onSelect: (SpaceQuickDirectory) -> Void

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        OverviewBentoCard(padding: Theme.spacing16) {
            VStack(alignment: .leading, spacing: Theme.spacing8) {
                Text(group.title)
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                VStack(spacing: 0) {
                    ForEach(Array(group.directories.enumerated()), id: \.element.id) { index, directory in
                        if index > 0 {
                            Hairline(color: Theme.borderSubtle)
                                .padding(.leading, Theme.spacing8 + Theme.spaceQuickIconSize + Theme.spacing12)
                                .padding(.trailing, Theme.spacing8)
                                .padding(.vertical, Theme.spacing2)
                        }
                        SpaceIntroDirectoryRow(
                            directory: directory,
                            itemCount: itemCounts[directory.path],
                            action: { onSelect(directory) }
                        )
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct SpaceIntroDirectoryRow: View {
    let directory: SpaceQuickDirectory
    let itemCount: Int?
    let action: () -> Void

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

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
            .padding(.vertical, Theme.spacing6)
            .contentShape(Rectangle())
            .background(rowBackground)
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration)) {
                isHovered = hovering
            }
        }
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

/// 下段浮卡：一张视角分组，内部 4 行可点击视角，行间缩进发丝线。
struct SpaceIntroPerspectiveCard: View {
    let title: String
    let items: [SpacePerspectiveItem]
    let onSelect: (SpacePerspectiveItem) -> Void

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        OverviewBentoCard(padding: Theme.spacing16) {
            VStack(alignment: .leading, spacing: Theme.spacing8) {
                Text(title)
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                VStack(spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        if index > 0 {
                            Hairline(color: Theme.borderSubtle)
                                .padding(.leading, Theme.spacing8 + Theme.spacing20 + Theme.spacing8)
                                .padding(.trailing, Theme.spacing8)
                                .padding(.vertical, Theme.spacing2)
                        }
                        SpaceIntroPerspectiveRow(item: item, action: { onSelect(item) })
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct SpaceIntroPerspectiveRow: View {
    let item: SpacePerspectiveItem
    let action: () -> Void

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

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
        .onHover { hovering in
            withAnimation(reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration)) {
                isHovered = hovering
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(item.title)：\(item.detail)")
    }

    private var rowBackground: some View {
        RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous)
            .fill(isHovered ? Theme.surfaceSubtle : Color.clear)
    }
}
