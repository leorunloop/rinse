import RinseContract
import SwiftUI

/// 空间页 52pt 统一顶栏：全局五段胶囊常驻居中，左槽仅在 `RINSE` 与 `< 返回` 间切换。
///
/// 局部四段视角切换（目录 / 大文件 / 久未变动 / 重复文件）已下沉到内容区顶部工具行，
/// 避免与全局导航抢占同一槽位；本顶栏不挂整栏动画，避免返回时文字重影或抖动。
struct SpaceHeaderBar: View {
    let space: SpaceViewModel
    let isFullScreen: Bool
    var isFullDiskAccess = true
    /// 回到空间初始入口态；扫描中由外层触发取消，浏览态释放会话。
    let onBackToIntro: () -> Void
    var onChooseDirectory: () -> Void = {}

    @Environment(\.colorSchemeContrast) private var contrast

    private var showsBack: Bool {
        Self.showsBack(in: space.phase)
    }

    /// 二级子页标题：扫描目录写「扫描XX」，直达视角写「查找XX」，浏览结果态写「空间」。
    private var pageTitle: String {
        Self.pageTitle(
            phase: space.phase,
            scopeTitle: space.scopeTitle,
            targetMode: space.scanTargetMode
        )
    }

    /// 计算空间页二级子页短标题，便于单元测试校验。
    package static func pageTitle(
        phase: SpaceViewModel.Phase,
        scopeTitle: String,
        targetMode: SpaceViewModel.Mode
    ) -> String {
        guard phase == .scanning else { return "空间" }
        if targetMode == .directory {
            return "扫描\(scopeTitle)"
        }
        return "查找\(targetMode.title)"
    }

    /// 扫描中与浏览结果态统一在左侧显示 `<` 返回按钮，右上角不再重复放「取消」胶囊。
    package static func showsBack(in phase: SpaceViewModel.Phase) -> Bool {
        switch phase {
        case .scanning, .browsing: true
        case .intro, .failed: false
        }
    }

    /// 聚焦模式：仅在一级态（入口、失败）显示全局五段胶囊，二级任务页让出顶栏。
    package static func showsTopNav(in phase: SpaceViewModel.Phase) -> Bool {
        switch phase {
        case .intro, .failed: true
        case .scanning, .browsing: false
        }
    }

    var body: some View {
        HStack(alignment: .center, spacing: Theme.spacing4) {
            if showsBack {
                ChromeBackButton(title: pageTitle, action: onBackToIntro)
                    .help(space.phase == .scanning ? "取消扫描并返回空间首页 (Esc)" : "返回空间首页 (Esc)")
                    .accessibilityLabel(space.phase == .scanning ? "取消扫描并返回空间首页" : "返回空间首页")
            } else {
                BrandWordmark()
            }

            Spacer(minLength: Theme.spacing16)

            trailingStatus
        }
        .pageHeaderChrome(isFullScreen: isFullScreen)
    }

    @ViewBuilder private var trailingStatus: some View {
        if space.isApplying {
            Text("正在移入废纸篓")
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.accent)
        } else if space.phase == .scanning {
            SpaceScanElapsedClock(space: space, contrast: contrast)
        } else if space.phase == .browsing {
            browsingControls
        }
    }

    private var browsingControls: some View {
        HStack(spacing: Theme.spacing4) {
            scopeMenu
            Button(snapshotsButtonTitle) {
                space.openSnapshotsSheet()
            }
            .buttonStyle(ChromeGhostToolbarButtonStyle())
            Button {
                Task { await space.rescan() }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(Theme.fontCaption)
            }
            .buttonStyle(ChromeGhostIconButtonStyle())
            .help("重新扫描")
            .accessibilityLabel("重新扫描")
        }
        .fixedSize()
    }

    private var scopeMenu: some View {
        SpaceScopeMenuButton(
            scopeTitle: space.scopeTitle,
            isFullDiskAccess: isFullDiskAccess,
            onChooseDirectory: onChooseDirectory,
            onSelectScope: { scope in Task { await space.startScan(scope: scope) } }
        )
    }

    private var snapshotsButtonTitle: String {
        if let count = space.snapshotReport?.snapshots.count, count > 0 {
            return "本地快照 (\(count))"
        }
        return "本地快照"
    }
}

/// 顶栏目录范围下拉菜单：与相邻 `ChromeGhostToolbarButtonStyle` 保持一致的悬停暖灰底反馈。
private struct SpaceScopeMenuButton: View {
    let scopeTitle: String
    let isFullDiskAccess: Bool
    let onChooseDirectory: () -> Void
    let onSelectScope: (SpaceScanScope) -> Void

    @Environment(\.colorSchemeContrast) private var contrast
    @State private var isHovered = false

    var body: some View {
        Menu {
            Button("切换目录…") {
                onChooseDirectory()
            }
            .help(isFullDiskAccess ? "选择要分析的目录" : "选择目录后，macOS 可能请求访问权限")
            Divider()
            Button("主目录 (~)") {
                onSelectScope(.home)
            }
            Button("整个磁盘") {
                onSelectScope(.fullDisk)
            }
        } label: {
            HStack(spacing: Theme.spacing4) {
                Text(scopeTitle)
                    .font(Theme.fontCaption)
                    .foregroundStyle(isHovered ? Theme.textPrimary : Theme.textSecondary)
                Image(systemName: "chevron.down")
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
            }
            .padding(.horizontal, Theme.spacing8)
            .frame(minHeight: Theme.spacing28, maxHeight: Theme.spacing28)
            .background(
                isHovered ? Theme.segmentedTrack : Color.clear,
                in: RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .onReliableHover { isHovered = $0 }
    }
}

/// 独立订阅扫描进度的耗时读数，隔离高频刷新，避免连带重绘顶栏左侧的 `ChromeBackButton`。
private struct SpaceScanElapsedClock: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let space: SpaceViewModel
    let contrast: ColorSchemeContrast

    var body: some View {
        let clock = DisplayFormat.elapsedClock(seconds: Int((space.progress?.elapsedMs ?? 0) / 1_000))
        Text(clock)
            .font(Theme.fontCaptionMono)
            .foregroundStyle(Theme.textTertiary(for: contrast))
            .monospacedDigit()
            .contentTransition(.numericText())
            .animation(
                reduceMotion ? nil : .easeOut(duration: Theme.numericTransitionDuration),
                value: clock
            )
    }
}
