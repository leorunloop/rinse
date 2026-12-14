import AppKit
import RinseContract
import SwiftUI

/// 一组内容完全相同的文件。
struct SpaceDuplicateGroupCard: View {
    @Bindable var space: SpaceViewModel
    let group: SpaceDuplicateGroup
    let onExclude: (SpaceEntry) -> Void

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(Theme.borderSubtle)
            ForEach(Array(group.entries.enumerated()), id: \.element.id) { index, entry in
                SpaceDuplicateFileRow(
                    space: space,
                    group: group,
                    entry: entry,
                    onExclude: onExclude
                )
                if index < group.entries.count - 1 {
                    Divider()
                        .overlay(Theme.borderSubtle)
                        .padding(.leading, Theme.spacing32)
                }
            }
        }
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radiusCard))
        .overlay {
            RoundedRectangle(cornerRadius: Theme.radiusCard)
                .strokeBorder(Theme.cardBorder(for: contrast, isHovered: false))
        }
        .shadow(
            color: Theme.cardShadow,
            radius: Theme.cardShadowRadius,
            x: 0,
            y: Theme.cardShadowY
        )
        .clipShape(RoundedRectangle(cornerRadius: Theme.radiusCard))
    }

    private var header: some View {
        HStack(spacing: Theme.spacing8) {
            Image(systemName: "doc.on.doc")
                .font(Theme.fontInlineIcon)
                .foregroundStyle(Theme.accent)
                .accessibilityHidden(true)
            Text(DisplayFormat.byteCount(group.logicalBytes))
                .font(Theme.fontCaption)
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
                .font(Theme.fontMicro)
                .foregroundStyle(Theme.textSecondary)
                .monospacedDigit()
        }
        .padding(.horizontal, Theme.spacing16)
        .frame(height: Theme.spacing32 + Theme.spacing16)
    }
}

/// 重复组内的一行文件。
private struct SpaceDuplicateFileRow: View {
    @Bindable var space: SpaceViewModel
    let group: SpaceDuplicateGroup
    let entry: SpaceEntry
    let onExclude: (SpaceEntry) -> Void

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    private var isStaged: Bool { space.stagedEntries[entry.id] != nil }
    private var isLocked: Bool { space.isLockedAsLastDuplicateCopy(entry, in: group) }
    private var canStage: Bool { space.canStage(entry) && (!isLocked || isStaged) }

    var body: some View {
        HStack(spacing: Theme.spacing12) {
            stageButton
            Button {
                space.select(entry)
            } label: {
                rowContent
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, Theme.spacing16)
        .frame(minHeight: Theme.spacing32 + Theme.spacing16, maxHeight: Theme.spacing32 + Theme.spacing16)
        .background(rowBackground)
        .simultaneousGesture(
            TapGesture(count: 2).onEnded {
                SpaceQuickLook.toggle(path: entry.path)
            }
        )
        .onHover { isHovered = $0 }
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
        Group {
            if space.selectedEntryID == entry.id {
                Theme.surfaceRaised
            } else if isHovered {
                Theme.surfaceSubtle
            } else {
                Color.clear
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration), value: isHovered)
    }

    private var stageButton: some View {
        Button {
            space.toggleStage(entry)
        } label: {
            Image(systemName: isStaged ? "checkmark.square.fill" : "square")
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
                .font(Theme.fontTableNumber)
                .foregroundStyle(Theme.textPrimary)
                .monospacedDigit()
                .frame(minWidth: Theme.spaceSizeColumnWidth, alignment: .trailing)
        }
        .contentShape(Rectangle())
    }

    private var parentPath: String {
        let parent = (entry.path as NSString).deletingLastPathComponent
        let home = NSHomeDirectory()
        if parent == home { return "~" }
        if parent.hasPrefix(home + "/") {
            return "~" + parent.dropFirst(home.count)
        }
        return parent
    }

    private var modifiedAge: String {
        guard entry.modifiedUnix > 0 else { return "时间未知" }
        let now = UInt64(Date().timeIntervalSince1970)
        let days = entry.modifiedUnix < now ? (now - entry.modifiedUnix) / 86_400 : 0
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
