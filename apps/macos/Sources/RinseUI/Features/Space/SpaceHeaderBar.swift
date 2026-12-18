import SwiftUI

/// 空间页 52pt 统一顶栏：遵循全站统一导航规则。
///
/// 一级页（初始入口、失败态）左侧放 `RINSE` 字标、中间显示四段胶囊；
/// 二级子页（扫描中、浏览结果态）左侧切为 `< 标题`、中间隐藏胶囊以专注当前任务。
struct SpaceHeaderBar: View {
    let space: SpaceViewModel
    let isFullScreen: Bool
    let isScanning: Bool
    let isSpaceScanning: Bool
    let onNavigate: (AppRoute) -> Void
    /// 回到空间初始入口态；扫描中由外层触发取消，浏览态释放会话。
    let onBackToIntro: () -> Void

    @Environment(\.colorSchemeContrast) private var contrast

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

    /// 仅扫描中与浏览结果态属于空间二级子页，左侧显示返回入口。
    package static func showsBack(in phase: SpaceViewModel.Phase) -> Bool {
        phase == .scanning || phase == .browsing
    }

    /// 一级页显示四段胶囊；二级子页隐藏胶囊以保持全站一致。
    package static func showsTopNav(in phase: SpaceViewModel.Phase) -> Bool {
        !showsBack(in: phase)
    }

    private var backHelp: String {
        space.phase == .scanning ? "取消扫描并返回空间首页 (Esc)" : "返回空间首页 (Esc)"
    }

    var body: some View {
        HStack(alignment: .center, spacing: Theme.spacing4) {
            if showsBack {
                Button(action: onBackToIntro) {
                    Image(systemName: "chevron.left")
                }
                .buttonStyle(IconButtonStyle())
                .keyboardShortcut(.cancelAction)
                .help(backHelp)
                .accessibilityLabel(space.phase == .scanning ? "取消扫描并返回空间首页" : "返回空间首页")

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
            }
        }
    }

    @ViewBuilder private var trailingStatus: some View {
        if space.isApplying {
            Text("正在移入废纸篓")
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.accent)
        } else if space.phase == .scanning {
            HStack(spacing: Theme.spacing12) {
                Text(DisplayFormat.elapsedPreciseClock(milliseconds: space.progress?.elapsedMs ?? 0))
                    .font(Theme.fontCaptionMono)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                Button("取消扫描", action: onBackToIntro)
                    .buttonStyle(TextButtonStyle())
            }
        }
    }
}
