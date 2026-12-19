import AppKit
import RinseContract
import SwiftUI

/// 一组内容完全相同的文件。
struct SpaceDuplicateGroupCard: View {
    @Bindable var space: SpaceViewModel
    let group: SpaceDuplicateGroup
    let hoveredEntryID: UInt32?
    let onHoverChanged: (UInt32, Bool) -> Void
    let onExclude: (SpaceEntry) -> Void

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(spacing: 0) {
            header
            Hairline(color: Theme.borderSubtle)
            VStack(spacing: Theme.spacing2) {
                ForEach(group.entries) { entry in
                    SpaceDuplicateFileRow(
                        space: space,
                        group: group,
                        entry: entry,
                        isHovered: hoveredEntryID == entry.id,
                        onHoverChanged: { hovering in onHoverChanged(entry.id, hovering) },
                        onExclude: onExclude
                    )
                }
            }
            .padding(.vertical, Theme.spacing6)
        }
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous)
                .strokeBorder(Theme.cardBorder(for: contrast, isHovered: false))
        }
        .shadow(
            color: Theme.cardShadow,
            radius: Theme.cardShadowRadius,
            x: 0,
            y: Theme.cardShadowY
        )
        .clipShape(RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous))
    }

    private var header: some View {
        HStack(spacing: Theme.spacing8) {
            Image(systemName: "doc.on.doc")
                .font(Theme.fontInlineIcon)
                .foregroundStyle(Theme.accent)
                .accessibilityHidden(true)
            Text(DisplayFormat.byteCount(group.logicalBytes))
                .font(Theme.fontBodyMedium)
                .foregroundStyle(Theme.textPrimary)
                .monospacedDigit()
            Text("单文件")
                .font(Theme.fontMicro)
                .foregroundStyle(Theme.textTertiary(for: contrast))
            Text("共 \(group.entries.count) 份")
                .font(Theme.fontMicro)
                .foregroundStyle(Theme.textSecondary)
                .padding(.horizontal, Theme.spacing8)
                .padding(.vertical, Theme.spacing2)
                .background(Theme.surfaceSubtle, in: Capsule())
            Spacer()
            Text("可释放 \(DisplayFormat.byteCount(group.reclaimableBytes))")
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textSecondary)
                .monospacedDigit()
        }
        .padding(.horizontal, Theme.spacing16)
        .frame(height: Theme.spacing32 + Theme.spacing16)
    }
}

/// 重复组内的一行文件：统一圆形勾选框、SF Pro 等宽数字与父级托管悬停态。
private struct SpaceDuplicateFileRow: View {
    @Bindable var space: SpaceViewModel
    let group: SpaceDuplicateGroup
    let entry: SpaceEntry
    let isHovered: Bool
    let onHoverChanged: (Bool) -> Void
    let onExclude: (SpaceEntry) -> Void

    @Environment(\.colorSchemeContrast) private var contrast

    private var isSelected: Bool { space.selectedEntryID == entry.id }
    private var isStaged: Bool { space.stagedEntries[entry.id] != nil }
    private var isLocked: Bool { space.isLockedAsLastDuplicateCopy(entry, in: group) }
    private var canStage: Bool { space.canStage(entry) && (!isLocked || isStaged) }

    var body: some View {
        ZStack(alignment: .leading) {
            rowBackground
            HStack(spacing: Theme.spacing8) {
                stageButton
                Button {
                    space.select(entry)
                } label: {
                    rowContent
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, Theme.spacing12)
            .frame(
                maxWidth: .infinity,
                minHeight: Theme.spaceRowHeight,
                maxHeight: Theme.spaceRowHeight,
                alignment: .leading
            )
        }
        .simultaneousGesture(
            TapGesture(count: 2).onEnded {
                SpaceQuickLook.toggle(path: entry.path)
            }
        )
        .onReliableHover(perform: onHoverChanged)
        .contextMenu {
            Button("快速查看") { SpaceQuickLook.toggle(path: entry.path) }
            Button("在 Finder 中显示") { SpaceQuickLook.reveal(path: entry.path) }
            Button("复制完整路径") { SpaceQuickLook.copyPath(entry.path) }
            if !entry.protected {
                Button("加入排除列表") { onExclude(entry) }
            }
        }
    }

    private var rowBackground: some View {
        RoundedRectangle(cornerRadius: Theme.radiusSurface, style: .continuous)
            .fill(
                isSelected
                    ? Theme.railSelectedFill
                    : (isHovered ? Theme.surfaceSubtle : Color.clear)
            )
            .padding(.horizontal, Theme.spacing6)
            .padding(.vertical, Theme.spacing2)
    }

    private var stageButton: some View {
        Button {
            space.toggleStage(entry)
        } label: {
            Image(systemName: isStaged ? "checkmark.circle.fill" : "circle")
                .font(Theme.fontBody)
                .foregroundStyle(
                    canStage
                        ? (isStaged ? Theme.accent : Theme.textTertiary(for: contrast))
                        : Theme.textTertiary(for: contrast)
                )
                .opacity(canStage ? 1 : Theme.disabledOpacity)
                .frame(width: Theme.spacing20, height: Theme.spacing20)
        }
        .buttonStyle(.plain)
        .disabled(!canStage)
        .help(stageHelp)
        .accessibilityLabel(isStaged ? "取消选择 \(entry.name)" : "选择 \(entry.name)")
    }

    private var rowContent: some View {
        HStack(spacing: Theme.spacing12) {
            Image(nsImage: SpaceIconCache.icon(for: entry.path))
                .resizable()
                .scaledToFit()
                .frame(width: Theme.spaceRowIconSize, height: Theme.spaceRowIconSize)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Theme.spacing2) {
                Text(entry.name)
                    .font(Theme.fontBodyMedium)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                Text(parentPath)
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: Theme.spacing8)
            Text(modifiedAge)
                .font(Theme.fontMicro)
                .foregroundStyle(Theme.textTertiary(for: contrast))
                .monospacedDigit()
            Text(DisplayFormat.byteCount(entry.allocBytes))
                .font(isSelected ? Theme.fontBodyMedium : Theme.fontBody)
                .foregroundStyle(isSelected ? Theme.textPrimary : Theme.textSecondary)
                .monospacedDigit()
                .frame(minWidth: Theme.spaceSizeColumnWidth, alignment: .trailing)
        }
        .contentShape(Rectangle())
    }

    private var parentPath: String {
        DisplayFormat.abbreviatedHomePath((entry.path as NSString).deletingLastPathComponent)
    }

    private var modifiedAge: String {
        guard entry.modifiedUnix > 0 else { return "时间未知" }
        let now = UInt64(Date().timeIntervalSince1970)
        let days = entry.modifiedUnix < now ? (now - entry.modifiedUnix) / 86_400 : 0
        if days > 3_650 {
            return String(DisplayFormat.dateTime(unixSeconds: entry.modifiedUnix).prefix(10))
        }
        return DisplayFormat.age(days: days)
    }

    private var stageHelp: String {
        if entry.protected {
            return entry.protectedReason ?? "受保护项目不可清理"
        }
        if entry.tags.contains(.dataless) {
            return "仅在云端，不占本地空间"
        }
        if isLocked {
            return "每组至少保留 1 份"
        }
        return isStaged ? "已暂存，移入废纸篓后可撤销" : "暂存，移入废纸篓后可撤销"
    }
}
