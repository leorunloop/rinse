import AppKit
import RinseContract
import SwiftUI

/// 空间透视只读页：引导、扫描、结果与错误四态，以及键盘预览闭环。
struct SpaceView: View {
    @Bindable var space: SpaceViewModel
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
                onNavigate: onNavigate
            )
            content
        }
        .background(Theme.background)
        .overlay(alignment: .bottom) {
            if space.phase == .browsing, !space.effectiveStagedEntries.isEmpty {
                SpaceStagingBar(space: space)
                    .padding(.horizontal, Theme.spacing24)
                    .padding(.bottom, Theme.spacing16)
            }
        }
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
                ScrollView(.vertical) {
                    SpaceResultsView(
                        space: space,
                        isFullDiskAccess: isFullDiskAccess,
                        onChooseDirectory: chooseDirectory,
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
                    .pageContentFrame(scrollableMinHeight: proxy.size.height)
                    .padding(.bottom, stagingClearance)
                }
                .scrollIndicators(.never)
            } else {
                nonBrowsingContent
                    .pageContentFrame()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var stagingClearance: CGFloat {
        guard space.phase == .browsing, !space.effectiveStagedEntries.isEmpty else { return 0 }
        return Theme.spaceStagingBarClearance
    }

    @ViewBuilder private var nonBrowsingContent: some View {
        switch space.phase {
        case .intro:
            SpaceIntroView(
                onHome: { Task { await space.startScan(scope: .home) } },
                onChoose: chooseDirectory
            )
        case .scanning:
            SpaceScanProgressView(space: space) {
                Task { await space.cancelScan() }
            }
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
