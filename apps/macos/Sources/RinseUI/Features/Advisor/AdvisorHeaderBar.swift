import RinseContract
import SwiftUI

/// 顾问页 52pt 统一顶栏：单页对话流常驻五段主导航胶囊。
///
/// 仅在「模型管理」二级子页隐藏主导航并切为 `< 模型管理`；
/// 当存在对话记录或正在推理时，右侧显示无底色轻量的 `+ 新对话` 按钮；
/// 当本地存在历史会话时，右侧显示无底色单色历史图标以呼出白瓷历史抽屉。
struct AdvisorHeaderBar: View {
    let advisor: AdvisorViewModel
    let isFullScreen: Bool
    let isHistoryOpen: Bool
    let onReturnFromProviders: () -> Void
    let onNewConversation: () -> Void
    let onToggleHistory: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isNewChatHovered = false
    @State private var isHistoryHovered = false

    /// 聚焦模式：除模型管理二级子页外，全程保留全局五段导航胶囊。
    package static func showsTopNav(isManagingProviders: Bool) -> Bool {
        !isManagingProviders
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
        if advisor.isManagingProviders {
            ChromeBackButton(title: "模型管理", action: onReturnFromProviders)
                .help("返回顾问 (Esc)")
                .accessibilityLabel("返回顾问")
        } else {
            BrandWordmark()
        }
    }

    @ViewBuilder private var trailingControls: some View {
        if !advisor.isManagingProviders {
            HStack(spacing: Theme.spacing4) {
                if advisor.hasConversation {
                    newConversationButton
                        .transition(reduceMotion ? .identity : .opacity)
                }
                if !advisor.historySessions.isEmpty {
                    historyButton
                        .transition(reduceMotion ? .identity : .opacity)
                }
            }
            .animation(
                reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration),
                value: advisor.hasConversation
            )
            .animation(
                reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration),
                value: advisor.historySessions.isEmpty
            )
        }
    }

    private var newConversationButton: some View {
        Button(action: onNewConversation) {
            HStack(spacing: Theme.spacing4) {
                Image(systemName: "plus")
                    .font(Theme.fontCaption)
                Text("新对话")
                    .font(Theme.fontBodyMedium)
            }
            .foregroundStyle(isNewChatHovered ? Theme.textPrimary : Theme.textSecondary)
            .padding(.horizontal, Theme.spacing8)
            .frame(height: Theme.buttonHeight)
            .background(
                isNewChatHovered ? Theme.segmentedHoverFill : Color.clear,
                in: RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous))
        }
        .buttonStyle(.plain)
        .help("开启新对话")
        .accessibilityLabel("开启新对话")
        .animation(
            reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration),
            value: isNewChatHovered
        )
        .onReliableHover { isNewChatHovered = $0 }
    }

    private var historyButton: some View {
        Button(action: onToggleHistory) {
            Image(systemName: "clock.arrow.circlepath")
                .font(Theme.fontCardIcon)
                .foregroundStyle(
                    (isHistoryHovered || isHistoryOpen) ? Theme.textPrimary : Theme.textSecondary
                )
                .frame(width: Theme.buttonHeight, height: Theme.buttonHeight)
                .background(
                    isHistoryHovered ? Theme.segmentedHoverFill : Color.clear,
                    in: RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous)
                )
                .contentShape(RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous))
        }
        .buttonStyle(.plain)
        .help("历史记录")
        .accessibilityLabel("历史记录")
        .animation(
            reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration),
            value: isHistoryHovered
        )
        .onReliableHover { isHistoryHovered = $0 }
    }
}
