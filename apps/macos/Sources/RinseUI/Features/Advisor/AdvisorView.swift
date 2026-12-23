import RinseContract
import SwiftUI

/// 顶栏第五入口「顾问」主容器：单页对话流 + 底部 24pt 固定白瓷提问盒 + 向上白瓷模型选择浮层。
///
/// 仅「模型管理」使用 `NavigationPushStage` 二级推入；欢迎态、推理中、结果与多轮追问全部原地衔接。
struct AdvisorView: View {
    private static let composerMaxWidth: CGFloat = 680
    private static let modelPopoverBottomOffset: CGFloat = 50

    let model: AppModel
    @Bindable var advisor: AdvisorViewModel
    let isFullScreen: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isModelPickerOpen = false
    @State private var isHistoryDrawerOpen = false

    var body: some View {
        VStack(spacing: 0) {
            AdvisorHeaderBar(
                advisor: advisor,
                isFullScreen: isFullScreen,
                isHistoryOpen: isHistoryDrawerOpen,
                onReturnFromProviders: { advisor.returnFromProviders() },
                onNewConversation: {
                    isModelPickerOpen = false
                    isHistoryDrawerOpen = false
                    advisor.startNewConversation()
                },
                onToggleHistory: {
                    isModelPickerOpen = false
                    isHistoryDrawerOpen.toggle()
                }
            )
            NavigationPushStage(isPushed: advisor.isManagingProviders) {
                conversationWorkspace
                    .pageContentFrame()
            } detail: {
                AdvisorProvidersView(advisor: advisor)
                    .pageContentFrame()
            }
        }
        .overlay(alignment: .topTrailing) {
            ZStack(alignment: .topTrailing) {
                if isHistoryDrawerOpen, !advisor.isManagingProviders {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { isHistoryDrawerOpen = false }
                        .ignoresSafeArea()
                        .zIndex(1)

                    AdvisorHistoryDrawer(
                        advisor: advisor,
                        onDismiss: { isHistoryDrawerOpen = false }
                    )
                    .padding(.top, Theme.chromeBarHeight + Theme.spacing6)
                    .padding(.trailing, Theme.pagePadding)
                    .padding(.bottom, Theme.pagePadding)
                    .transition(
                        reduceMotion
                            ? .identity
                            : .opacity.combined(with: .scale(scale: 0.96, anchor: .topTrailing))
                    )
                    .zIndex(2)
                }
            }
            .animation(
                reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration),
                value: isHistoryDrawerOpen
            )
        }
        .onChange(of: isModelPickerOpen) { _, open in
            if open { isHistoryDrawerOpen = false }
        }
        .onChange(of: advisor.isManagingProviders) { _, managing in
            if managing {
                isModelPickerOpen = false
                isHistoryDrawerOpen = false
            }
        }
        .onExitCommand {
            if isHistoryDrawerOpen {
                isHistoryDrawerOpen = false
            } else if isModelPickerOpen {
                isModelPickerOpen = false
            }
        }
        .floatingToast(
            advisor.activeToast,
            placement: AdvisorHeaderBar.showsTopNav(isManagingProviders: advisor.isManagingProviders)
                ? .bottom : .topChrome,
            onDismiss: { advisor.dismissToast() }
        )
    }

    private var conversationWorkspace: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                Group {
                    if advisor.hasConversation {
                        AdvisorResultView(
                            model: model,
                            advisor: advisor
                        )
                        .id(advisor.activeSessionID)
                        .background(Theme.background)
                        .transition(Theme.pageRevealTransition(reduceMotion: reduceMotion))
                    } else {
                        AdvisorIntroView(model: model, advisor: advisor)
                            .background(Theme.background)
                            .transition(Theme.pageRevealTransition(reduceMotion: reduceMotion))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .animation(
                    Theme.pageRevealAnimation(reduceMotion: reduceMotion),
                    value: advisor.hasConversation
                )

                AdvisorComposerCard(
                    model: model,
                    advisor: advisor,
                    isModelPickerOpen: $isModelPickerOpen,
                    onOpenProviders: {
                        isModelPickerOpen = false
                        isHistoryDrawerOpen = false
                        advisor.openProvidersManager()
                    }
                )
                .frame(maxWidth: Self.composerMaxWidth)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if isModelPickerOpen {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { isModelPickerOpen = false }
                    .ignoresSafeArea()
                    .zIndex(1)

                HStack {
                    AdvisorModelPickerPopover(
                        advisor: advisor,
                        onDismiss: { isModelPickerOpen = false },
                        onManageModels: { advisor.openProvidersManager() }
                    )
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: Self.composerMaxWidth)
                .padding(.bottom, Self.modelPopoverBottomOffset)
                .transition(
                    reduceMotion
                        ? .identity
                        : .opacity.combined(with: .scale(scale: 0.96, anchor: .bottomLeading))
                )
                .zIndex(2)
            }
        }
        .animation(
            reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration),
            value: isModelPickerOpen
        )
    }
}

/// 向上展开的白瓷模型选择浮层：仅展示已配置模型列表 + 底部唯一「管理模型…」入口。
private struct AdvisorModelPickerPopover: View {
    private static let popoverWidth: CGFloat = 232
    private static let maxListHeight: CGFloat = 220
    private static let manageFont = Font.system(size: 12.5, weight: .regular)

    @Bindable var advisor: AdvisorViewModel
    let onDismiss: () -> Void
    let onManageModels: () -> Void

    @Environment(\.colorSchemeContrast) private var contrast
    @State private var hoveredRowID: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spacing2) {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.spacing2) {
                    ForEach(advisor.config.providers) { provider in
                        providerRow(provider)
                    }
                }
            }
            .scrollIndicators(.hidden)
            .frame(maxHeight: Self.maxListHeight)
            .fixedSize(horizontal: false, vertical: true)

            Hairline(color: Theme.cardBorder)
                .padding(.vertical, Theme.spacing4)

            manageRow
        }
        .padding(Theme.spacing6)
        .frame(width: Self.popoverWidth, alignment: .leading)
        .porcelainPopoverSurface()
        .onReliableHover { inside in
            if !inside { hoveredRowID = nil }
        }
    }

    private func providerRow(_ provider: AIProviderConfig) -> some View {
        let isSelected = advisor.config.activeProviderID == provider.id
        let isHovered = hoveredRowID == provider.id
        let primaryTitle =
            provider.modelID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? provider.displayName
            : provider.modelID

        return Button {
            advisor.selectActiveProvider(provider.id)
            onDismiss()
        } label: {
            HStack(spacing: Theme.spacing8) {
                VStack(alignment: .leading, spacing: Theme.spacing2) {
                    Text(primaryTitle)
                        .font(isSelected ? Theme.fontBodyMedium : Theme.fontBody)
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(provider.displayName)
                        .font(Theme.fontMicro)
                        .foregroundStyle(Theme.textTertiary(for: contrast))
                        .lineLimit(1)
                }
                Spacer(minLength: Theme.spacing8)
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(Theme.fontCaption)
                        .foregroundStyle(Theme.accent)
                }
            }
            .padding(.horizontal, Theme.spacing8)
            .padding(.vertical, Theme.spacing6)
            .background(
                isHovered ? Theme.cardControlFill : Theme.cardControlFill.opacity(0),
                in: RoundedRectangle(cornerRadius: Theme.popoverRowCornerRadius, style: .continuous)
            )
            .contentShape(
                RoundedRectangle(cornerRadius: Theme.popoverRowCornerRadius, style: .continuous)
            )
        }
        .buttonStyle(.plain)
        .onReliableHover { hovering in
            if hovering {
                hoveredRowID = provider.id
            } else if hoveredRowID == provider.id {
                hoveredRowID = nil
            }
        }
    }

    private var manageRow: some View {
        let isHovered = hoveredRowID == "manage-models"

        return Button {
            onDismiss()
            onManageModels()
        } label: {
            HStack(spacing: Theme.spacing8) {
                Image(systemName: "slider.horizontal.3")
                    .font(Theme.fontCaption)
                    .foregroundStyle(isHovered ? Theme.textPrimary : Theme.textSecondary)
                Text("管理模型…")
                    .font(Self.manageFont)
                    .foregroundStyle(isHovered ? Theme.textPrimary : Theme.textSecondary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Theme.spacing8)
            .padding(.vertical, Theme.spacing6)
            .background(
                isHovered ? Theme.cardControlFill : Theme.cardControlFill.opacity(0),
                in: RoundedRectangle(cornerRadius: Theme.popoverRowCornerRadius, style: .continuous)
            )
            .contentShape(
                RoundedRectangle(cornerRadius: Theme.popoverRowCornerRadius, style: .continuous)
            )
        }
        .buttonStyle(.plain)
        .onReliableHover { hovering in
            if hovering {
                hoveredRowID = "manage-models"
            } else if hoveredRowID == "manage-models" {
                hoveredRowID = nil
            }
        }
    }
}
