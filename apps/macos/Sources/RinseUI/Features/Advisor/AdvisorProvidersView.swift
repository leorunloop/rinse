import RinseContract
import SwiftUI

/// 顾问二级子页面：主窗口内左右双栏模型与供应商管理工作台（零弹框套娃，宽敞可滚动）。
struct AdvisorProvidersView: View {
    private static let sidebarWidth: CGFloat = 248

    @Bindable var advisor: AdvisorViewModel
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var hoveredRowID: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.cardGap) {
            HStack(alignment: .top, spacing: Theme.cardGap) {
                sidebarCard
                    .frame(width: Self.sidebarWidth)
                detailCard
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            AdvisorSafetyFooter()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    // MARK: 左侧栏 · 方案 A 无行间分割线列表

    private var sidebarCard: some View {
        BentoCard(padding: Theme.spacing8) {
            VStack(alignment: .leading, spacing: Theme.spacing8) {
                Text("引擎与供应商")
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                    .padding(.horizontal, Theme.spacing8)
                    .padding(.top, Theme.spacing8)

                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: Theme.spacing4) {
                        sidebarRow(
                            id: AdvisorConfig.offlineProviderID,
                            title: "仅离线规则（默认）",
                            subtitle: "零网络 · 启发式规则",
                            symbol: "cpu",
                            isActive: advisor.config.activeProviderID == AdvisorConfig.offlineProviderID,
                            isSelected: advisor.editingProviderDraft == nil
                        ) {
                            advisor.selectOfflineDefaultInManager()
                        }

                        if !advisor.config.providers.isEmpty || advisor.isCreatingNewProvider {
                            Text("已配置供应商")
                                .font(Theme.fontMicro)
                                .foregroundStyle(Theme.textTertiary(for: contrast))
                                .padding(.horizontal, Theme.spacing8)
                                .padding(.top, Theme.spacing8)
                                .padding(.bottom, Theme.spacing2)
                        }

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

                        if advisor.isCreatingNewProvider, let draft = advisor.editingProviderDraft {
                            sidebarRow(
                                id: "draft-\(draft.id)",
                                title: draft.displayName.isEmpty ? "新建供应商" : draft.displayName,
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

                Hairline(color: Theme.borderSubtle)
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
                    .foregroundStyle(Theme.accent)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Theme.spacing8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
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
        return Button(action: action) {
            HStack(spacing: Theme.spacing8) {
                IconBadge(
                    systemName: symbol,
                    font: Theme.fontMicro,
                    foreground: isSelected ? Theme.accent : Theme.textSecondary,
                    background: isSelected ? Theme.accentSubtle : Theme.surfaceRaised,
                    size: Theme.spacing24
                )
                VStack(alignment: .leading, spacing: Theme.spacing2) {
                    Text(title)
                        .font(Theme.fontBodyMedium)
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
            .contentShape(Rectangle())
            .listRowBackground(isSelected: isSelected, isHovered: isHovered)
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
            offlineDetailCard
        }
    }

    private var offlineDetailCard: some View {
        let isOfflineActive = advisor.config.activeProviderID == AdvisorConfig.offlineProviderID
        return BentoCard(padding: Theme.spacing24) {
            VStack(alignment: .leading, spacing: Theme.spacing16) {
                HStack(spacing: Theme.spacing12) {
                    IconBadge(
                        systemName: "cpu",
                        font: Theme.fontTitle,
                        size: Theme.spaceInspectorHeaderIconSize
                    )
                    VStack(alignment: .leading, spacing: Theme.spacing2) {
                        Text("仅离线规则（默认）")
                            .font(Theme.fontTitle)
                            .foregroundStyle(Theme.textPrimary)
                        Text("零网络请求、零 Token 费用，基于本机扫描快照与启发式规则直接生成建议")
                            .font(Theme.fontCaption)
                            .foregroundStyle(Theme.textSecondary)
                    }
                    Spacer()
                    if isOfflineActive {
                        StatusBadge(
                            title: "当前生效",
                            foreground: Theme.accent,
                            background: Theme.accentSubtle,
                            horizontalPadding: Theme.spacing8
                        )
                    }
                }

                Hairline(color: Theme.borderSubtle)

                VStack(alignment: .leading, spacing: Theme.spacing8) {
                    infoBullet("安全护栏始终开启：所有建议均在本地校验路径白名单与全局排除列表。")
                    infoBullet("按需升级模型能力：随时可添加 OpenAI / Anthropic / Gemini / DeepSeek / OpenRouter 或本机 Ollama。")
                    infoBullet("费用完全透明：外部模型由你直连自付 Token，Rinse 不做云端中转、不加价。")
                }

                Spacer()

                HStack(spacing: Theme.spacing12) {
                    if !isOfflineActive {
                        Button("设为当前引擎") {
                            advisor.selectActiveProvider(AdvisorConfig.offlineProviderID)
                        }
                        .buttonStyle(SecondaryButtonStyle())
                    }
                    Button("添加外部模型供应商") {
                        advisor.startNewProviderDraft()
                    }
                    .buttonStyle(PrimaryButtonStyle())
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func infoBullet(_ text: String) -> some View {
        HStack(alignment: .top, spacing: Theme.spacing8) {
            StatusDot(color: Theme.accent, diameter: Theme.spacing4)
                .padding(.top, Theme.spacing6)
            Text(text)
                .font(Theme.fontBody)
                .foregroundStyle(Theme.textSecondary)
        }
    }
}
