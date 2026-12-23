import RinseContract
import SwiftUI

/// 顾问页 52pt 统一顶栏：严格遵循 `SpaceHeaderBar` 的一二级导航规则。
///
/// 一级页（入口态、失败态）左侧放 `RINSE` 字标、中间显示五段主导航胶囊；
/// 二级子页（模型管理、诊断中、结果态）隐藏主导航胶囊，左侧切为 `< 顾问` 返回。
struct AdvisorHeaderBar: View {
    let advisor: AdvisorViewModel
    let isFullScreen: Bool
    let onReturnToIntro: () -> Void
    let onShowPayload: () -> Void
    let onRediagnose: () -> Void

    @Environment(\.colorSchemeContrast) private var contrast

    /// 聚焦模式：仅在一级态（入口、失败）显示全局五段胶囊，二级任务页让出顶栏。
    package static func showsTopNav(in phase: AdvisorViewModel.Phase) -> Bool {
        switch phase {
        case .intro, .failed: true
        case .providers, .diagnosing, .result: false
        }
    }

    var body: some View {
        HStack(alignment: .center, spacing: Theme.spacing4) {
            leadingTitle
            Spacer(minLength: Theme.spacing16)
            trailingControls
        }
        .pageHeaderChrome(isFullScreen: isFullScreen)
    }

    @ViewBuilder private var leadingTitle: some View {
        switch advisor.phase {
        case .intro, .failed:
            BrandWordmark()
        case .diagnosing:
            ChromeBackButton(title: "正在诊断", action: onReturnToIntro)
                .help("取消诊断并返回顾问首页 (Esc)")
                .accessibilityLabel("取消诊断并返回顾问首页")
        case .providers:
            ChromeBackButton(title: "模型管理", action: onReturnToIntro)
                .help("返回顾问首页 (Esc)")
                .accessibilityLabel("返回顾问首页")
        case .result:
            ChromeBackButton(title: "诊断结果", action: onReturnToIntro)
                .help("返回顾问首页 (Esc)")
                .accessibilityLabel("返回顾问首页")
        }
    }

    @ViewBuilder private var trailingControls: some View {
        switch advisor.phase {
        case .intro, .failed, .diagnosing:
            EmptyView()
        case .providers:
            Text("当前引擎：\(advisor.config.activeEngineLabel)")
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textTertiary(for: contrast))
                .lineLimit(1)
        case .result:
            HStack(spacing: Theme.spacing4) {
                Button("脱敏载荷", action: onShowPayload)
                    .buttonStyle(ChromeGhostToolbarButtonStyle())
                Button(action: onRediagnose) {
                    Image(systemName: "arrow.clockwise")
                        .font(Theme.fontCaption)
                }
                .buttonStyle(ChromeGhostIconButtonStyle())
                .help("重新诊断")
                .accessibilityLabel("重新诊断")
            }
            .fixedSize()
        }
    }
}
