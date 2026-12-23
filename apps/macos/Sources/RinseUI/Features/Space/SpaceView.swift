import AppKit
import RinseContract
import SwiftUI

/// 空间透视只读页：引导、扫描、主从双栏结果与错误四态，以及键盘预览闭环。
struct SpaceView: View {
    @Bindable var space: SpaceViewModel
    /// 共享顾问状态机：供空间页 AI 判别复用当前激活引擎与钥匙串密钥。
    let advisor: AdvisorViewModel
    /// 真实磁盘读数；供初始入口态直接复用，避免额外内核调用。
    let disk: DiskStat?
    let isFullScreen: Bool
    let isFullDiskAccess: Bool
    let excludedPaths: [String]
    let installedAppNames: [String]
    let homePath: String
    let onOpenFDAGuide: () -> Void
    let onOpenAdvisorProviders: () -> Void
    /// 由 AppModel 把路径原子写入全局排除列表。
    let onExcludePath: (String) async -> String?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            SpaceHeaderBar(
                space: space,
                isFullScreen: isFullScreen,
                isFullDiskAccess: isFullDiskAccess,
                onBackToIntro: backToIntro,
                onChooseDirectory: chooseDirectory
            )
            NavigationPushStage(
                isPushed: space.phase != .intro,
                root: { introContent },
                detail: { pushedContent }
            )
        }
        .background(Theme.background)
        .floatingToast(
            space.ai.activeToast,
            placement: SpaceHeaderBar.showsTopNav(in: space.phase) ? .bottom : .topChrome,
            onDismiss: { space.ai.dismissToast() }
        )
        .sheet(isPresented: $space.isShowingConfirmSheet) {
            SpaceConfirmSheet(space: space)
        }
        .sheet(isPresented: $space.isShowingSnapshotsSheet) {
            SpaceSnapshotsSheet(space: space)
        }
        .focusable()
        .focusEffectDisabled()
        .focused($isFocused)
        .onAppear {
            isFocused = true
        }
        .onKeyPress(phases: .down) { press in
            handleKey(press)
        }
    }

    private var pushedStageID: Int {
        switch space.phase {
        case .scanning: 1
        case .browsing: 2
        case .failed: 3
        case .intro: 0
        }
    }

    private var introContent: some View {
        GeometryReader { proxy in
            SpaceIntroView(
                disk: disk,
                itemCounts: space.quickDirectoryItemCounts,
                onLoadItemCounts: { groups in
                    await space.loadQuickDirectoryItemCountsIfNeeded(for: groups)
                },
                onScan: { scope, mode in
                    Task { await space.startScan(scope: scope, initialMode: mode) }
                },
                onChoose: chooseDirectory,
                onOpenSnapshots: { space.openSnapshotsSheet() }
            )
            .pageContentFrame(scrollableMinHeight: proxy.size.height)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var pushedContent: some View {
        GeometryReader { proxy in
            ZStack {
                switch space.phase {
                case .browsing:
                    browsingContent(containerHeight: proxy.size.height)
                        .animation(
                            reduceMotion ? nil : Theme.gentleSpring,
                            value: space.effectiveStagedEntries.isEmpty
                        )
                case .scanning:
                    SpaceScanProgressView(space: space)
                        .pageContentFrame(scrollableMinHeight: proxy.size.height)
                case .failed(let message):
                    SpaceFailureView(
                        message: message,
                        onRetry: { Task { await space.retryScan() } },
                        onReset: { Task { await space.resetToIntro() } }
                    )
                    .pageContentFrame(scrollableMinHeight: proxy.size.height)
                case .intro:
                    EmptyView()
                }
            }
            .id(pushedStageID)
            .background(Theme.background)
            .transition(Theme.pageRevealTransition(reduceMotion: reduceMotion))
            .animation(Theme.pageRevealAnimation(reduceMotion: reduceMotion), value: pushedStageID)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private static let primaryModes: [SpaceViewModel.Mode] = [
        .directory, .largeFiles, .staleFiles, .duplicates,
    ]

    private var browsingModeBar: some View {
        HStack(spacing: Theme.spacing12) {
            SegmentedPillControl(
                options: Self.primaryModes,
                selection: space.mode,
                title: \.title,
                onSelect: { mode in Task { await space.selectMode(mode) } }
            )
            Spacer()
        }
    }

    @ViewBuilder
    private func browsingContent(containerHeight: CGFloat) -> some View {
        if space.mode == .duplicates {
            VStack(spacing: Theme.cardGap) {
                browsingModeBar
                    .padding(.horizontal, Theme.pagePadding)

                if let report = space.lastApplyReport {
                    SpaceApplyResultBanner(
                        report: report,
                        rollback: space.lastRollbackReport,
                        review: space.lastReview,
                        isBusy: space.isApplying,
                        onRollback: { Task { await space.rollbackLastApply() } },
                        onOpenTrash: FinderActions.openTrash,
                        onDismiss: { space.dismissApplyResult() }
                    )
                    .padding(.horizontal, Theme.pagePadding)
                }

                ScrollView(.vertical) {
                    resultsStage
                        .padding(.horizontal, Theme.pagePadding)
                        .padding(.bottom, Theme.spacing8)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .scrollIndicators(.never)
                .clipped()

                if !space.effectiveStagedEntries.isEmpty {
                    SpaceStagingBar(space: space)
                        .padding(.horizontal, Theme.pagePadding)
                }
            }
            .padding(.top, Theme.pageTopPadding)
            .padding(.bottom, Theme.pagePadding)
            .frame(
                maxWidth: Theme.pageMaxWidth,
                minHeight: containerHeight,
                maxHeight: containerHeight,
                alignment: .top
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        } else {
            VStack(spacing: Theme.cardGap) {
                browsingModeBar

                if let report = space.lastApplyReport {
                    SpaceApplyResultBanner(
                        report: report,
                        rollback: space.lastRollbackReport,
                        review: space.lastReview,
                        isBusy: space.isApplying,
                        onRollback: { Task { await space.rollbackLastApply() } },
                        onOpenTrash: FinderActions.openTrash,
                        onDismiss: { space.dismissApplyResult() }
                    )
                }

                HStack(alignment: .top, spacing: Theme.cardGap) {
                    resultsStage
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

                    inspectorPanel
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

                if !space.effectiveStagedEntries.isEmpty {
                    SpaceStagingBar(space: space)
                }
            }
            .padding(.top, Theme.pageTopPadding)
            .padding(.horizontal, Theme.pagePadding)
            .padding(.bottom, Theme.pagePadding)
            .frame(
                maxWidth: Theme.pageMaxWidth,
                minHeight: containerHeight,
                maxHeight: containerHeight,
                alignment: .top
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    private var resultsStage: some View {
        SpaceResultsView(
            space: space,
            isFullDiskAccess: isFullDiskAccess,
            onOpenFDAGuide: onOpenFDAGuide,
            onGuide: { space.guide($0) },
            onExclude: { entry in
                Task {
                    if let error = await onExcludePath(entry.path) {
                        space.errorMessage = error
                    } else {
                        await space.reloadAfterExclusion(entry)
                    }
                }
            },
            onAnalyzeAI: {
                if space.mode == .duplicates {
                    space.ai.analyzeTopDuplicateGroups(
                        groups: space.duplicateSnapshot?.page?.groups ?? [],
                        advisor: advisor,
                        excludedPaths: excludedPaths,
                        home: homePath
                    )
                } else {
                    space.ai.analyzeCurrentList(
                        space: space,
                        advisor: advisor,
                        excludedPaths: excludedPaths,
                        installedAppNames: installedAppNames,
                        home: homePath
                    )
                }
            },
            onAnalyzeDuplicateGroup: { group in
                space.ai.analyzeSingleDuplicateGroup(
                    group,
                    advisor: advisor,
                    excludedPaths: excludedPaths,
                    home: homePath
                )
            }
        )
    }

    private var inspectorPanel: some View {
        let selected = space.selectedEntry
        let sameNameCount =
            if let selected {
                space.entries.filter { $0.name == selected.name }.count
            } else {
                0
            }
        return SpaceInspectorCard(
            entry: selected,
            verdict: selected.flatMap { space.ai.verdict(for: $0.id, in: space) },
            isAnalyzingVerdict: selected.map { space.ai.analyzingEntryID == $0.id } ?? false,
            sameNameCount: sameNameCount,
            isDirectoryMode: space.mode == .directory,
            isStaged: selected.map { space.stagedEntries[$0.id] != nil } ?? false,
            hasStagedItems: !space.effectiveStagedEntries.isEmpty,
            canStage: selected.map { space.canStage($0) } ?? false,
            isApplying: space.isApplying,
            onLoadTopChildren: { entry in
                await space.inspectorTopChildren(for: entry.id)
            },
            onOpenDirectory: { entry in
                Task { await space.open(entry) }
            },
            onPreview: { entry in
                SpaceQuickLook.toggle(path: entry.path)
            },
            onReveal: { entry in
                SpaceQuickLook.reveal(path: entry.path)
            },
            onTrash: { entry in
                if space.stagedEntries[entry.id] == nil {
                    space.toggleStage(entry)
                }
                space.requestApply()
            },
            onToggleStage: { entry in
                space.toggleStage(entry)
            },
            onGuide: { space.guide($0) },
            onAnalyzeVerdict: { entry in
                space.ai.analyzeSingleEntry(
                    entry,
                    space: space,
                    advisor: advisor,
                    excludedPaths: excludedPaths,
                    installedAppNames: installedAppNames,
                    home: homePath
                )
            },
            onOpenAdvisorProviders: onOpenAdvisorProviders
        )
    }

    /// 从扫描中或浏览结果态回到空间初始入口：扫描中先取消，浏览态释放旧会话。
    private func backToIntro() {
        Task {
            if space.phase == .scanning {
                await space.cancelScan()
            } else {
                await space.resetToIntro()
            }
        }
    }

    private func chooseDirectory() {
        guard let path = SpaceDirectoryPicker.choose() else { return }
        Task { await space.startScan(scope: .customPath(path)) }
    }

    private func handleKey(_ press: KeyPress) -> KeyPress.Result {
        guard space.phase == .browsing else { return .ignored }
        switch press.key {
        case .space:
            guard let selected = space.selectedEntry else { return .ignored }
            SpaceQuickLook.toggle(path: selected.path)
            return .handled
        case .return:
            guard let selected = space.selectedEntry else { return .ignored }
            if press.modifiers.contains(.command) {
                SpaceQuickLook.reveal(path: selected.path)
            } else if selected.kind == .dir {
                Task { await space.open(selected) }
            } else {
                SpaceQuickLook.toggle(path: selected.path)
            }
            return .handled
        case .delete:
            Task { await space.goBack() }
            return .handled
        case .upArrow:
            space.moveSelection(by: -1)
            refreshPreview()
            return .handled
        case .downArrow:
            space.moveSelection(by: 1)
            refreshPreview()
            return .handled
        default:
            return .ignored
        }
    }

    private func refreshPreview() {
        guard let selected = space.selectedEntry else { return }
        SpaceQuickLook.updateIfVisible(path: selected.path)
    }
}
