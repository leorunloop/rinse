import RinseContract
import SwiftUI

/// 顾问二级子页面：主窗口内左右双栏模型与供应商管理工作台（零弹框套娃，宽敞可滚动）。
struct AdvisorProvidersView: View {
    private static let sidebarWidth: CGFloat = 248

    @Bindable var advisor: AdvisorViewModel
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var hoveredRowID: String?
    @State private var isAddButtonHovered = false

    var body: some View {
        HStack(alignment: .top, spacing: Theme.cardGap) {
            sidebarCard
                .frame(width: Self.sidebarWidth)
            detailCard
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    // MARK: 左侧栏 · 温润中性选中态 + 单点生效标识

    private var sidebarCard: some View {
        BentoCard(padding: Theme.spacing8) {
            VStack(alignment: .leading, spacing: Theme.spacing8) {
                Text("我的模型供应商")
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                    .padding(.horizontal, Theme.spacing8)
                    .padding(.top, Theme.spacing8)

                if advisor.config.providers.isEmpty && !advisor.isCreatingNewProvider {
                    VStack(spacing: Theme.spacing6) {
                        Text("尚未配置供应商")
                            .font(Theme.fontCaption)
                            .foregroundStyle(Theme.textTertiary(for: contrast))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView(.vertical) {
                        VStack(alignment: .leading, spacing: Theme.spacing2) {
                            ForEach(advisor.config.providers) { provider in
                                sidebarRow(
                                    id: provider.id,
                                    title: provider.displayName,
                                    subtitle: provider.modelID.isEmpty
                                        ? provider.protocolDialect.title
                                        : provider.modelID,
                                    symbol: "network",
                                    isActive: advisor.config.activeProviderID == provider.id,
                                    isSelected: !advisor.isCreatingNewProvider
                                        && advisor.editingProviderDraft?.id == provider.id
                                ) {
                                    advisor.selectProviderForEditing(provider)
                                }
                            }

                            if advisor.isCreatingNewProvider,
                                let draft = advisor.editingProviderDraft
                            {
                                sidebarRow(
                                    id: "draft-\(draft.id)",
                                    title: draft.displayName.isEmpty
                                        ? "新建供应商"
                                        : draft.displayName,
                                    subtitle: "尚未保存",
                                    symbol: "plus.circle",
                                    isActive: false,
                                    isSelected: true
                                ) {}
                            }
                        }
                    }
                    .scrollIndicators(.never)
                    .onReliableHover { inside in
                        if !inside { hoveredRowID = nil }
                    }
                }

                Hairline(color: Theme.cardBorder)
                    .padding(.horizontal, Theme.spacing8)

                Button {
                    advisor.startNewProviderDraft()
                } label: {
                    HStack(spacing: Theme.spacing6) {
                        Image(systemName: "plus")
                            .font(Theme.fontCaption)
                        Text("添加自定义供应商")
                            .font(Theme.fontCaption)
                    }
                    .foregroundStyle(isAddButtonHovered ? Theme.textPrimary : Theme.textSecondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Theme.spacing8)
                    .background(
                        isAddButtonHovered ? Theme.cardControlFill : Theme.cardControlFill.opacity(0),
                        in: RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onReliableHover { isAddButtonHovered = $0 }
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    private func sidebarRow(
        id: String,
        title: String,
        subtitle: String,
        symbol: String,
        isActive: Bool,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        let isHovered = hoveredRowID == id
        let rowFill: Color =
            if isSelected {
                Theme.cardControlHoverFill
            } else if isHovered {
                Theme.cardControlFill
            } else {
                Theme.cardControlFill.opacity(0)
            }

        return Button(action: action) {
            HStack(spacing: Theme.spacing8) {
                IconBadge(
                    systemName: symbol,
                    font: Theme.fontMicro,
                    foreground: isSelected ? Theme.textPrimary : Theme.textSecondary,
                    background: isSelected ? Theme.surface : Theme.cardControlFill,
                    size: Theme.spacing24
                )
                VStack(alignment: .leading, spacing: Theme.spacing2) {
                    Text(title)
                        .font(isSelected ? Theme.fontBodyMedium : Theme.fontBody)
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(Theme.fontMicro)
                        .foregroundStyle(Theme.textTertiary(for: contrast))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: Theme.spacing4)
                if isActive {
                    StatusDot(color: Theme.accent, diameter: Theme.spaceLegendDot)
                        .help("当前生效引擎")
                }
            }
            .padding(.horizontal, Theme.spacing8)
            .padding(.vertical, Theme.spacing8)
            .background(
                rowFill,
                in: RoundedRectangle(cornerRadius: Theme.radiusChip + 2, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: Theme.radiusChip + 2, style: .continuous))
        }
        .buttonStyle(.plain)
        .onReliableHover { hovering in
            if hovering {
                hoveredRowID = id
            } else if hoveredRowID == id {
                hoveredRowID = nil
            }
        }
    }

    // MARK: 右侧详情 / 编辑白瓷卡

    @ViewBuilder private var detailCard: some View {
        if let draft = advisor.editingProviderDraft {
            AdvisorProviderEditorPane(
                advisor: advisor,
                initialProvider: draft,
                initialAPIKey: advisor.isCreatingNewProvider
                    ? ""
                    : advisor.loadRawKey(for: draft.id),
                isCreatingNew: advisor.isCreatingNewProvider
            )
            .id("\(draft.id)-\(advisor.isCreatingNewProvider)")
        } else {
            emptyDetailCard
        }
    }

    private var emptyDetailCard: some View {
        BentoCard(padding: Theme.spacing24) {
            VStack(spacing: Theme.spacing16) {
                IconBadge(
                    systemName: "network",
                    font: Theme.fontTitle,
                    foreground: Theme.textSecondary,
                    background: Theme.cardControlFill,
                    size: Theme.spaceInspectorHeaderIconSize
                )
                VStack(spacing: Theme.spacing6) {
                    Text("配置你的模型供应商")
                        .font(Theme.fontTitle)
                        .foregroundStyle(Theme.textPrimary)
                    Text("直连 OpenAI、Anthropic、Gemini、DeepSeek、OpenRouter 或本机 Ollama；API Key 仅存本机钥匙串")
                        .font(Theme.fontCaption)
                        .foregroundStyle(Theme.textSecondary)
                        .multilineTextAlignment(.center)
                }
                Button("添加模型供应商") {
                    advisor.startNewProviderDraft()
                }
                .buttonStyle(PrimaryButtonStyle())
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
