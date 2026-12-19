import AppKit
import RinseContract
import SwiftUI

/// 空间结果浏览区左侧主卡片：集成式单行标题栏与去分割线的内部独立滚动列表。
struct SpaceResultsView: View {
    @Bindable var space: SpaceViewModel
    let isFullDiskAccess: Bool
    let onOpenFDAGuide: () -> Void
    let onGuide: (SpaceGuideTarget) -> Void
    /// 把路径加入全局排除列表。
    let onExclude: (SpaceEntry) -> Void

    @Environment(\.colorSchemeContrast) private var contrast
    @State private var hoveredEntryID: UInt32?

    private var maxEntryBytes: UInt64 {
        max(1, space.entries.map(\.allocBytes).max() ?? 1)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spacing12) {
            if let report = space.lastApplyReport {
                SpaceApplyResultBanner(
                    report: report,
                    rollback: space.lastRollbackReport,
                    review: space.lastReview,
                    isBusy: space.isApplying,
                    onRollback: { Task { await space.rollbackLastApply() } },
                    onOpenTrash: { SpaceTrash.open() },
                    onDismiss: { space.dismissApplyResult() }
                )
            }

            if let error = space.errorMessage {
                SpaceErrorBanner(message: error)
            }

            if space.mode == .duplicates {
                duplicatesLayout
            } else {
                listCard
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var duplicatesLayout: some View {
        VStack(alignment: .leading, spacing: Theme.cardGap) {
            HStack(spacing: Theme.spacing8) {
                Text("重复文件")
                    .font(Theme.fontCardTitle)
                    .foregroundStyle(Theme.textPrimary)
                if let page = space.duplicateSnapshot?.page, page.totalGroups > 0 {
                    Text(
                        "\(DisplayFormat.groupedCount(UInt64(page.totalGroups))) 组"
                            + " · 最多可释放 \(DisplayFormat.byteCount(page.totalReclaimableBytes))"
                    )
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                    .monospacedDigit()
                }
                if !isFullDiskAccess,
                    let skipped = space.snapshot?.volume?.inaccessibleDirCount,
                    skipped > 0
                {
                    restrictedBadge(skipped)
                }
                Spacer(minLength: Theme.spacing8)
                SpaceToolbarView(space: space)
            }
            SpaceDuplicatesView(space: space, onExclude: onExclude)
        }
    }

    private var listCard: some View {
        VStack(spacing: 0) {
            cardHeader
            Hairline(color: Theme.borderSubtle)
            listBody
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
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

    private var cardHeader: some View {
        HStack(spacing: Theme.spacing8) {
            headerIdentity
            Spacer(minLength: Theme.spacing8)
            SpaceToolbarView(space: space)
        }
        .padding(.horizontal, Theme.spacing16)
        .padding(.vertical, Theme.spacing12)
    }

    @ViewBuilder private var headerIdentity: some View {
        if space.mode == .directory {
            directoryHeaderIdentity
        } else {
            HStack(spacing: Theme.spacing8) {
                Text(space.mode.title)
                    .font(Theme.fontCardTitle)
                    .foregroundStyle(Theme.textPrimary)
                Text(headerSummary)
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                    .monospacedDigit()
            }
        }
    }

    private var directoryHeaderIdentity: some View {
        HStack(spacing: Theme.spacing8) {
            if space.canGoBack {
                Button {
                    Task { await space.goBack() }
                } label: {
                    Image(systemName: "chevron.left")
                        .font(Theme.fontCaption)
                }
                .buttonStyle(IconButtonStyle())
                .help("返回上级目录")
                .accessibilityLabel("返回上级目录")

                ScrollView(.horizontal) {
                    HStack(spacing: Theme.spacing4) {
                        ForEach(Array(space.breadcrumbs.enumerated()), id: \.element.id) { index, item in
                            if index > 0 {
                                Image(systemName: "chevron.right")
                                    .font(Theme.fontMicro)
                                    .foregroundStyle(Theme.textTertiary(for: contrast))
                                    .accessibilityHidden(true)
                            }
                            Button(item.name) {
                                Task { await space.openDirectory(id: item.id) }
                            }
                            .buttonStyle(.plain)
                            .font(
                                index == space.breadcrumbs.count - 1
                                    ? Theme.fontCardTitle
                                    : Theme.fontCaption
                            )
                            .foregroundStyle(
                                index == space.breadcrumbs.count - 1
                                    ? Theme.textPrimary
                                    : Theme.textSecondary
                            )
                            .lineLimit(1)
                        }
                    }
                }
                .scrollIndicators(.never)
            } else {
                headerFolderIcon
                Text(space.breadcrumbs.last?.name ?? space.scopeTitle)
                    .font(Theme.fontCardTitle)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
            }

            Text(headerSummary)
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textTertiary(for: contrast))
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize()

            if !isFullDiskAccess,
                let skipped = space.snapshot?.volume?.inaccessibleDirCount,
                skipped > 0
            {
                restrictedBadge(skipped)
            }
        }
    }

    @ViewBuilder private var headerFolderIcon: some View {
        if let path = space.breadcrumbs.last?.path {
            Image(nsImage: SpaceIconCache.icon(for: path))
                .resizable()
                .scaledToFit()
                .frame(width: Theme.spaceHeaderFolderIconSize, height: Theme.spaceHeaderFolderIconSize)
                .accessibilityHidden(true)
        } else {
            Image(systemName: "folder.fill")
                .font(Theme.fontBody)
                .foregroundStyle(Theme.accent)
                .accessibilityHidden(true)
        }
    }

    private var headerSummary: String {
        let size = DisplayFormat.byteCount(space.totalAllocBytes)
        let count = DisplayFormat.groupedCount(UInt64(space.totalCount))
        return "\(size) · \(count) 项"
    }

    private func restrictedBadge(_ skipped: UInt64) -> some View {
        Button(action: onOpenFDAGuide) {
            HStack(spacing: Theme.spacing4) {
                Image(systemName: "lock.fill")
                    .font(Theme.fontMicro)
                Text("\(DisplayFormat.groupedCount(skipped)) 受限")
                    .font(Theme.fontMicro)
                    .monospacedDigit()
            }
            .foregroundStyle(Theme.caution)
            .padding(.horizontal, Theme.spacing6)
            .padding(.vertical, Theme.spacing2)
            .background(Theme.caution.opacity(Theme.tintFillOpacity), in: Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help("有 \(skipped) 个目录因权限跳过，点此开启完全磁盘访问")
    }

    private var listBody: some View {
        Group {
            if space.entries.isEmpty {
                emptyState
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let ceiling = maxEntryBytes
                ScrollView(.vertical) {
                    LazyVStack(spacing: Theme.spacing2) {
                        ForEach(space.entries) { entry in
                            SpaceEntryRow(
                                entry: entry,
                                barRatio: barRatio(for: entry, ceiling: ceiling),
                                isSelected: space.selectedEntryID == entry.id,
                                isHovered: hoveredEntryID == entry.id,
                                isStaged: space.stagedEntries[entry.id] != nil,
                                canStage: space.canStage(entry),
                                onHoverChanged: { hovering in
                                    if hovering {
                                        hoveredEntryID = entry.id
                                    } else if hoveredEntryID == entry.id {
                                        hoveredEntryID = nil
                                    }
                                },
                                onSelect: {
                                    space.select(entry)
                                },
                                onToggleStage: {
                                    space.toggleStage(entry)
                                },
                                onOpen: {
                                    Task { await space.open(entry) }
                                },
                                onPreview: {
                                    SpaceQuickLook.toggle(path: entry.path)
                                },
                                onReveal: {
                                    SpaceQuickLook.reveal(path: entry.path)
                                },
                                onCopyPath: {
                                    SpaceQuickLook.copyPath(entry.path)
                                },
                                onExclude: { onExclude(entry) },
                                onGuide: onGuide
                            )
                        }
                    }
                    .padding(.vertical, Theme.spacing6)
                }
                .scrollIndicators(.never)
                .onReliableHover { inside in
                    if !inside { hoveredEntryID = nil }
                }
                .onChange(of: space.mode) { hoveredEntryID = nil }
                .onChange(of: space.breadcrumbs.count) { hoveredEntryID = nil }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func barRatio(for entry: SpaceEntry, ceiling: UInt64) -> Double {
        if space.mode == .directory {
            return entry.shareRatio
        }
        return Double(entry.allocBytes) / Double(ceiling)
    }

    private var emptyState: some View {
        SpaceEmptyView(
            title: "这个视角下没有结果",
            detail: emptyDetail,
            canRelax: space.canRelaxThreshold,
            onRelax: { Task { await space.relaxThreshold() } },
            onRetry: { Task { await space.reloadCurrentView() } }
        )
    }

    private var emptyDetail: String {
        switch space.mode {
        case .directory:
            return "当前目录没有可展示的子项。"
        case .largeFiles:
            return "没有找到超过当前体积门槛的文件，可以放宽门槛再看看。"
        case .staleFiles:
            return "没有找到超过当前未变动天数的文件，可以放宽门槛再看看。"
        case .installersArchives:
            return "没有找到安装包或归档文件。"
        case .buildArtifacts:
            return "没有找到构建产物目录或文件。"
        case .mediaProjects:
            return "没有找到媒体或工程文件。"
        case .modelImages:
            return "没有找到模型或镜像文件。"
        case .duplicates:
            return "没有发现内容完全相同的文件。"
        }
    }
}

private struct SpaceErrorBanner: View {
    let message: String

    var body: some View {
        HStack(spacing: Theme.spacing8) {
            Image(systemName: "info.circle")
                .font(Theme.fontInlineIcon)
                .foregroundStyle(Theme.caution)
            Text(message)
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textSecondary)
            Spacer()
        }
        .padding(Theme.spacing12)
        .background(
            Theme.caution.opacity(Theme.tintFillOpacity),
            in: RoundedRectangle(cornerRadius: Theme.radiusChip)
        )
    }
}
