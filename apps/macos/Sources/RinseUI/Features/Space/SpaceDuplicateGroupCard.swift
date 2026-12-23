import AppKit
import RinseContract
import SwiftUI

/// 一组内容完全相同的文件。
struct SpaceDuplicateGroupCard: View {
    @Bindable var space: SpaceViewModel
    let group: SpaceDuplicateGroup
    let verdict: SpaceDuplicateGroupVerdict?
    let isAnalyzingVerdict: Bool
    let hoveredEntryID: UInt32?
    let onHoverChanged: (UInt32, Bool) -> Void
    let onExclude: (SpaceEntry) -> Void
    let onAnalyzeGroup: () -> Void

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
                        roleBadge: roleBadge(for: entry, verdict: verdict),
                        isHovered: hoveredEntryID == entry.id,
                        onHoverChanged: { hovering in onHoverChanged(entry.id, hovering) },
                        onExclude: onExclude
                    )
                }
            }
            .padding(.vertical, Theme.spacing6)
        }
        .cardChrome()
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
            StatusBadge(
                title: "共 \(group.entries.count) 份",
                foreground: Theme.textSecondary,
                background: Theme.surfaceSubtle,
                horizontalPadding: Theme.spacing8
            )
            if let verdict {
                groupVerdictChip(verdict.verdict)
            }
            Button(action: onAnalyzeGroup) {
                if isAnalyzingVerdict {
                    ProgressView()
                        .controlSize(.mini)
                } else {
                    HStack(spacing: Theme.spacing4) {
                        Image(systemName: verdict == nil ? "sparkles" : "arrow.clockwise")
                            .font(Theme.fontMicro)
                        if verdict == nil {
                            Text("AI 判别")
                                .font(Theme.fontMicro)
                        }
                    }
                    .foregroundStyle(verdict == nil ? Theme.accent : Theme.textTertiary(for: contrast))
                }
            }
            .buttonStyle(.plain)
            .disabled(isAnalyzingVerdict)
            .help(verdict == nil ? "分析这组重复文件该全删、留一还是保留" : "重新分析此组")
            .accessibilityLabel(verdict == nil ? "AI 判别此组重复文件" : "重新分析此组重复文件")
            Spacer()
            Text("可释放 \(DisplayFormat.byteCount(group.reclaimableBytes))")
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textSecondary)
                .monospacedDigit()
        }
        .padding(.horizontal, Theme.spacing16)
        .frame(height: Theme.spacing32 + Theme.spacing16)
    }

    private func verdictBanner(_ verdict: SpaceDuplicateGroupVerdict) -> some View {
        let canRecommendStage =
            (verdict.verdict == .deleteAll || verdict.verdict == .keepOne)
            && !verdict.recommendedDeleteEntryIDs.isEmpty
        return HStack(spacing: Theme.spacing8) {
            Image(systemName: verdict.guardedByLocalRule ? "lock.shield" : "sparkles")
                .font(Theme.fontMicro)
                .foregroundStyle(Theme.accent)
            Text(verdict.reason)
                .font(Theme.fontMicro)
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(2)
            Spacer(minLength: Theme.spacing8)
            if canRecommendStage {
                Button("按建议选中") {
                    space.ai.stageDuplicateRecommendations(
                        for: group,
                        verdict: verdict,
                        in: space
                    )
                }
                .buttonStyle(TintedPillButtonStyle())
                .fixedSize()
            }
        }
        .padding(.horizontal, Theme.spacing16)
        .padding(.vertical, Theme.spacing8)
        .background(Theme.surfaceSubtle)
    }

    private func groupVerdictChip(_ kind: SpaceDuplicateVerdictKind) -> some View {
        let label: String
        let fg: Color
        let bg: Color
        switch kind {
        case .deleteAll:
            label = "整组可删"
            fg = Theme.accent
            bg = Theme.accentSubtle
        case .keepOne:
            label = "留一删余"
            fg = Theme.accent
            bg = Theme.accentSubtle
        case .keepAll:
            label = "整组保留"
            fg = Theme.textTertiary(for: contrast)
            bg = Theme.surfaceSubtle
        case .review:
            label = "需确认"
            fg = Theme.caution
            bg = Theme.caution.opacity(Theme.tintFillOpacity)
        }
        return StatusBadge(title: label, foreground: fg, background: bg)
    }

    private func roleBadge(
        for entry: SpaceEntry,
        verdict: SpaceDuplicateGroupVerdict?
    ) -> SpaceVerdictKind? {
        guard let verdict else { return nil }
        if verdict.recommendedKeepEntryID == entry.id || verdict.verdict == .keepAll {
            return .keep
        }
        if verdict.recommendedDeleteEntryIDs.contains(entry.id) {
            return .delete
        }
        return nil
    }
}

/// 重复组内的一行文件：统一圆形勾选框、SF Pro 等宽数字与父级托管悬停态。
private struct SpaceDuplicateFileRow: View {
    @Bindable var space: SpaceViewModel
    let group: SpaceDuplicateGroup
    let entry: SpaceEntry
    let roleBadge: SpaceVerdictKind?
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
        Color.clear
            .listRowBackground(
                isSelected: isSelected,
                isHovered: isHovered,
                cornerRadius: Theme.radiusSurface
            )
            .padding(.horizontal, Theme.spacing6)
            .padding(.vertical, Theme.spacing2)
    }

    private var stageButton: some View {
        SelectionCircleButton(
            isSelected: isStaged,
            isEnabled: canStage,
            font: Theme.fontBody,
            frameSize: Theme.spacing20,
            accessibilityLabel: isStaged ? "取消选择 \(entry.name)" : "选择 \(entry.name)",
            helpText: stageHelp
        ) {
            space.toggleStage(entry)
        }
    }

    private var rowContent: some View {
        HStack(spacing: Theme.spacing12) {
            Image(nsImage: SpaceIconCache.icon(for: entry.path))
                .resizable()
                .scaledToFit()
                .frame(width: Theme.spaceRowIconSize, height: Theme.spaceRowIconSize)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Theme.spacing2) {
                HStack(spacing: Theme.spacing6) {
                    Text(entry.name)
                        .font(Theme.fontBodyMedium)
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    if let roleBadge {
                        SpaceVerdictBadge(verdict: roleBadge)
                    }
                }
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
        return isStaged ? "已加入待清理，移入废纸篓后可撤销" : "加入待清理，移入废纸篓后可撤销"
    }
}
