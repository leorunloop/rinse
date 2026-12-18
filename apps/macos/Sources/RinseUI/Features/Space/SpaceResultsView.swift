import AppKit
import RinseContract
import SwiftUI

/// 空间结果浏览区：Hero、工具栏、面包屑与只读列表。
struct SpaceResultsView: View {
    @Bindable var space: SpaceViewModel
    let isFullDiskAccess: Bool
    let onChooseDirectory: () -> Void
    let onOpenFDAGuide: () -> Void
    let onGuide: (SpaceGuideTarget) -> Void
    /// 把路径加入全局排除列表。
    let onExclude: (SpaceEntry) -> Void

    @Environment(\.colorSchemeContrast) private var contrast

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

            SpaceHeroCard(
                space: space,
                isFullDiskAccess: isFullDiskAccess,
                onChooseDirectory: onChooseDirectory,
                onOpenFDAGuide: onOpenFDAGuide
            )

            SpaceToolbarView(space: space)

            if space.mode == .directory {
                SpaceBreadcrumbBar(
                    breadcrumbs: space.breadcrumbs,
                    totalAllocBytes: space.totalAllocBytes,
                    canGoBack: space.canGoBack,
                    onBack: { Task { await space.goBack() } },
                    onSelect: { item in
                        Task { await space.openDirectory(id: item.id) }
                    }
                )
            }

            if let error = space.errorMessage {
                SpaceErrorBanner(message: error)
            }

            if space.mode == .duplicates {
                SpaceDuplicatesView(space: space, onExclude: onExclude)
            } else {
                listCard
            }

            SpaceSafetyFooter(isScanning: space.isScanning || space.isDuplicateScanning)
        }
    }

    private var listCard: some View {
        VStack(spacing: 0) {
            listHeader
            Divider()
                .overlay(Theme.borderSubtle)
            if space.entries.isEmpty {
                emptyState
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(Array(space.entries.enumerated()), id: \.element.id) { index, entry in
                        SpaceEntryRow(
                            entry: entry,
                            isSelected: space.selectedEntryID == entry.id,
                            isStaged: space.stagedEntries[entry.id] != nil,
                            canStage: space.canStage(entry),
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
                        if index < space.entries.count - 1 {
                            Divider()
                                .overlay(Theme.borderSubtle)
                                .padding(.leading, Theme.spacing32)
                        }
                    }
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

    private var listHeader: some View {
        HStack(spacing: Theme.spacing12) {
            Text(headerTitle)
                .font(Theme.fontMicro)
                .foregroundStyle(Theme.textTertiary(for: contrast))
            Spacer()
            Text("物理体积")
                .font(Theme.fontMicro)
                .foregroundStyle(Theme.textTertiary(for: contrast))
                .frame(minWidth: Theme.spaceSizeColumnWidth, alignment: .trailing)
            Text(" ")
                .frame(width: Theme.spacing8)
        }
        .padding(.horizontal, Theme.spacing16)
        .frame(height: Theme.spacing32)
    }

    private var headerTitle: String {
        switch space.mode {
        case .directory:
            return "名称 / 项目"
        case .largeFiles:
            return "大文件"
        case .staleFiles:
            return "久未变动"
        case .installersArchives:
            return "安装包与归档"
        case .buildArtifacts:
            return "构建产物"
        case .mediaProjects:
            return "媒体与工程"
        case .modelImages:
            return "模型与镜像"
        case .duplicates:
            return ""
        }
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
