import AppKit
import RinseContract
import SwiftUI

/// 空间透视只读页：引导、扫描、主从双栏结果与错误四态，以及键盘预览闭环。
struct SpaceView: View {
    @Bindable var space: SpaceViewModel
    /// 真实磁盘读数；供初始入口态直接复用，避免额外内核调用。
    let disk: DiskStat?
    let isFullScreen: Bool
    let isScanning: Bool
    let isSpaceScanning: Bool
    let isFullDiskAccess: Bool
    let onOpenFDAGuide: () -> Void
    /// 由 AppModel 把路径原子写入全局排除列表。
    let onExcludePath: (String) async -> String?
    let onNavigate: (AppRoute) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            SpaceHeaderBar(
                space: space,
                isFullScreen: isFullScreen,
                isScanning: isScanning,
                isSpaceScanning: isSpaceScanning,
                isFullDiskAccess: isFullDiskAccess,
                onNavigate: onNavigate,
                onBackToIntro: backToIntro,
                onChooseDirectory: chooseDirectory
            )
            content
        }
        .background(Theme.background)
        .sheet(isPresented: $space.isShowingConfirmSheet) {
            SpaceConfirmSheet(space: space)
        }
        .sheet(isPresented: $space.isShowingSnapshotsSheet) {
            SpaceSnapshotsSheet(space: space)
        }
        .focusable()
        .focused($isFocused)
        .onAppear {
            isFocused = true
        }
        .onKeyPress(phases: .down) { press in
            handleKey(press)
        }
        .animation(reduceMotion ? nil : Theme.gentleSpring, value: space.phase)
        .animation(reduceMotion ? nil : Theme.gentleSpring, value: space.effectiveStagedEntries.isEmpty)
    }

    private var content: some View {
        GeometryReader { proxy in
            if space.phase == .browsing {
                browsingContent(containerHeight: proxy.size.height)
            } else {
                // 初始 / 扫描中 / 失败三态是整屏仪表台，必须贴合窗口高度、不出现滚动。
                nonBrowsingContent
                    .pageContentFrame(scrollableMinHeight: proxy.size.height)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func browsingContent(containerHeight: CGFloat) -> some View {
        if space.mode == .duplicates {
            VStack(spacing: Theme.cardGap) {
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
            sameNameCount: sameNameCount,
            isDirectoryMode: space.mode == .directory,
            isStaged: selected.map { space.stagedEntries[$0.id] != nil } ?? false,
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
            onGuide: { space.guide($0) }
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

    @ViewBuilder private var nonBrowsingContent: some View {
        switch space.phase {
        case .intro:
            SpaceIntroView(
                disk: disk,
                onScan: { scope, mode in
                    Task { await space.startScan(scope: scope, initialMode: mode) }
                },
                onChoose: chooseDirectory,
                onOpenSnapshots: { space.openSnapshotsSheet() }
            )
        case .scanning:
            SpaceScanProgressView(space: space)
        case .failed(let message):
            SpaceFailureView(
                message: message,
                onRetry: { Task { await space.retryScan() } },
                onReset: { Task { await space.resetToIntro() } }
            )
        case .browsing:
            EmptyView()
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
