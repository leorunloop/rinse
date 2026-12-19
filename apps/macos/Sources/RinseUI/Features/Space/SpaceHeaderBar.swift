import SwiftUI

/// 空间页 52pt 统一顶栏：遵循全站统一导航规则，并在浏览结果态承接主视角切换与范围操作。
///
/// 一级页（初始入口、失败态）左侧放 `RINSE` 字标、中间显示四段主导航；
/// 扫描中左侧放短标题、右侧放整秒计时与取消胶囊；
/// 浏览结果态左侧切为 `< 空间`、中间居中四段视角胶囊、右侧放范围切换/本地快照/刷新。
struct SpaceHeaderBar: View {
    let space: SpaceViewModel
    let isFullScreen: Bool
    let isScanning: Bool
    let isSpaceScanning: Bool
    var isFullDiskAccess = true
    let onNavigate: (AppRoute) -> Void
    /// 回到空间初始入口态；扫描中由外层触发取消，浏览态释放会话。
    let onBackToIntro: () -> Void
    var onChooseDirectory: () -> Void = {}

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let primaryModes: [SpaceViewModel.Mode] = [
        .directory, .largeFiles, .staleFiles, .duplicates,
    ]

    private var showsBack: Bool {
        Self.showsBack(in: space.phase)
    }

    private var showsTopNav: Bool {
        Self.showsTopNav(in: space.phase)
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

    /// 仅浏览结果态在左侧显示 `<` 返回按钮；扫描中统一收口到右上角「取消」胶囊，避免双退出歧义。
    package static func showsBack(in phase: SpaceViewModel.Phase) -> Bool {
        phase == .browsing
    }

    /// 一级页显示四段胶囊；二级子页（扫描中、浏览结果态）隐藏胶囊以专注当前任务。
    package static func showsTopNav(in phase: SpaceViewModel.Phase) -> Bool {
        switch phase {
        case .intro, .failed: true
        case .scanning, .browsing: false
        }
    }

    var body: some View {
        HStack(alignment: .center, spacing: Theme.spacing4) {
            if showsBack {
                Button(action: onBackToIntro) {
                    Image(systemName: "chevron.left")
                }
                .buttonStyle(IconButtonStyle())
                .keyboardShortcut(.cancelAction)
                .help("返回空间首页 (Esc)")
                .accessibilityLabel("返回空间首页")

                Text(pageTitle)
                    .font(Theme.fontAction)
                    .foregroundStyle(Theme.textPrimary)
                    .accessibilityAddTraits(.isHeader)
            } else if space.phase == .scanning {
                Text(pageTitle)
                    .font(Theme.fontAction)
                    .foregroundStyle(Theme.textPrimary)
                    .accessibilityAddTraits(.isHeader)
            } else {
                Text("RINSE")
                    .font(Theme.fontAction)
                    .tracking(Theme.trackingWordmark)
                    .foregroundStyle(Theme.textPrimary)
            }

            Spacer(minLength: Theme.spacing16)

            trailingStatus
        }
        .pageHeaderChrome(isFullScreen: isFullScreen)
        .overlay(alignment: .center) {
            if showsTopNav {
                TopNavPill(
                    selection: .space,
                    isScanning: isScanning,
                    isSpaceScanning: isSpaceScanning,
                    onSelect: onNavigate
                )
            } else if space.phase == .browsing {
                browsingModePill
            }
        }
    }

    private var browsingModePill: some View {
        HStack(spacing: 0) {
            ForEach(Self.primaryModes, id: \.title) { mode in
                Button {
                    Task { await space.selectMode(mode) }
                } label: {
                    Text(mode.title)
                        .font(Theme.fontCaption)
                        .foregroundStyle(
                            space.mode == mode ? Theme.textPrimary : Theme.textSecondary
                        )
                        .padding(.horizontal, Theme.spacing12)
                        .padding(.vertical, Theme.spacing6)
                        .background {
                            if space.mode == mode {
                                Capsule()
                                    .fill(Theme.surface)
                                    .shadow(
                                        color: Theme.cardShadow,
                                        radius: Theme.segmentedShadowRadius,
                                        x: 0,
                                        y: Theme.segmentedShadowY
                                    )
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(space.mode == mode ? [.isSelected] : [])
            }
        }
        .padding(Theme.segmentedPadding)
        .background(Capsule().fill(Theme.segmentedTrack))
        .fixedSize()
        .animation(
            reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration),
            value: space.mode
        )
    }

    @ViewBuilder private var trailingStatus: some View {
        if space.isApplying {
            Text("正在移入废纸篓")
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.accent)
        } else if space.phase == .scanning {
            HStack(spacing: Theme.spacing12) {
                Text(DisplayFormat.elapsedClock(seconds: Int((space.progress?.elapsedMs ?? 0) / 1_000)))
                    .font(Theme.fontCaptionMono)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                Button("取消", action: onBackToIntro)
                    .buttonStyle(SecondaryButtonStyle())
                    .keyboardShortcut(.cancelAction)
                    .help("取消扫描并返回空间首页 (Esc)")
                    .accessibilityLabel("取消扫描并返回空间首页")
            }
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
            .buttonStyle(SpaceGhostToolbarButtonStyle())
            Button {
                Task { await space.rescan() }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(Theme.fontCaption)
            }
            .buttonStyle(SpaceGhostIconButtonStyle())
            .help("重新扫描")
            .accessibilityLabel("重新扫描")
        }
        .fixedSize()
    }

    private var scopeMenu: some View {
        Menu {
            Button("切换目录…") {
                onChooseDirectory()
            }
            .help(isFullDiskAccess ? "选择要分析的目录" : "选择目录后，macOS 可能请求访问权限")
            Divider()
            Button("主目录 (~)") {
                Task { await space.startScan(scope: .home) }
            }
            Button("整个磁盘") {
                Task { await space.startScan(scope: .fullDisk) }
            }
        } label: {
            HStack(spacing: Theme.spacing4) {
                Text(space.scopeTitle)
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textPrimary)
                Image(systemName: "chevron.down")
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
            }
            .padding(.horizontal, Theme.spacing8)
            .frame(minHeight: Theme.spacing28, maxHeight: Theme.spacing28)
            .contentShape(RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    private var snapshotsButtonTitle: String {
        if let count = space.snapshotReport?.snapshots.count, count > 0 {
            return "本地快照 (\(count))"
        }
        return "本地快照"
    }
}

/// 顶栏右上角无边框轻量文字按钮：常态透明，悬停出现极浅暖灰底。
private struct SpaceGhostToolbarButtonStyle: ButtonStyle {
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.fontCaption)
            .foregroundStyle(isHovered ? Theme.textPrimary : Theme.textSecondary)
            .padding(.horizontal, Theme.spacing8)
            .frame(minHeight: Theme.spacing28)
            .background(
                isHovered ? Theme.segmentedTrack : Color.clear,
                in: RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous)
            )
            .opacity(configuration.isPressed ? Theme.pressedOpacity : 1)
            .contentShape(RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous))
            .onReliableHover { isHovered = $0 }
    }
}

/// 顶栏右上角无边框轻量图标按钮：常态透明，悬停出现圆形浅暖灰底。
private struct SpaceGhostIconButtonStyle: ButtonStyle {
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isHovered ? Theme.textPrimary : Theme.textSecondary)
            .frame(width: Theme.spacing28, height: Theme.spacing28)
            .background(isHovered ? Theme.segmentedTrack : Color.clear, in: Circle())
            .opacity(configuration.isPressed ? Theme.pressedOpacity : 1)
            .contentShape(Circle())
            .onReliableHover { isHovered = $0 }
    }
}
