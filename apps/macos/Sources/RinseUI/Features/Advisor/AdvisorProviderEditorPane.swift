import RinseContract
import SwiftUI

/// 供应商管理二级子页右侧编辑面板：温润白瓷卡片、单主色克制、防误触删除与脏态保存反馈。
struct AdvisorProviderEditorPane: View {
    private static let presetWidth: CGFloat = 200
    private static let timeoutWidth: CGFloat = 148
    private static let headerIconButtonSize: CGFloat = 28

    @Bindable var advisor: AdvisorViewModel
    @State private var draft: AIProviderConfig
    @State private var apiKey: String
    @State private var savedProvider: AIProviderConfig
    @State private var savedAPIKey: String
    @State private var customHeaderName = ""
    @State private var customHeaderValue = ""
    @State private var fetchedModels: [String] = []
    @State private var isFetchingModels = false
    @State private var isTesting = false
    @State private var isAPIKeyVisible = false
    @State private var isConfirmingDelete = false
    @State private var isDeleteHovered = false
    @State private var isEyeHovered = false
    @State private var isFetchHovered = false
    @State private var isAdvancedExpanded: Bool
    @State private var isAdvancedHeaderHovered = false

    private let isCreatingNew: Bool
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        advisor: AdvisorViewModel,
        initialProvider: AIProviderConfig,
        initialAPIKey: String,
        isCreatingNew: Bool
    ) {
        self.advisor = advisor
        self.isCreatingNew = isCreatingNew
        _draft = State(initialValue: initialProvider)
        _apiKey = State(initialValue: initialAPIKey)
        _savedProvider = State(initialValue: initialProvider)
        _savedAPIKey = State(initialValue: initialAPIKey)
        if let first = initialProvider.extraHeaders.first {
            _customHeaderName = State(initialValue: first.key)
            _customHeaderValue = State(initialValue: first.value)
        }
        let hasAdvancedCustomValues =
            !initialProvider.fastModelID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || initialProvider.timeoutSeconds != 45
            || !initialProvider.extraHeaders.isEmpty
        _isAdvancedExpanded = State(initialValue: hasAdvancedCustomValues)
    }

    private var isActiveEngine: Bool {
        !isCreatingNew && advisor.config.activeProviderID == draft.id
    }

    private var hasUnsavedChanges: Bool {
        isCreatingNew || assembledDraft() != savedProvider || apiKey != savedAPIKey
    }

    private var canSave: Bool {
        hasUnsavedChanges && !draft.baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        BentoCard(padding: 0, isInteractive: false) {
            VStack(spacing: 0) {
                paneHeader
                Hairline(color: Theme.cardBorder)

                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: Theme.spacing20) {
                        identityRow
                        AdvisorFormFieldColumn(title: "接口协议") {
                            AdvisorDialectSegment(selection: $draft.protocolDialect)
                        }
                        endpointSection
                        credentialsAndModelSection
                        advancedSection
                    }
                    .padding(.horizontal, Theme.spacing24)
                    .padding(.vertical, Theme.spacing20)
                }
                .scrollIndicators(.automatic)
                .clipped()
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                Hairline(color: Theme.cardBorder)
                paneFooter
            }
        }
        .alert("删除「\(draft.displayName)」？", isPresented: $isConfirmingDelete) {
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) {
                advisor.deleteProvider(id: draft.id)
            }
        } message: {
            Text("将同时移除该供应商配置与本机钥匙串中的 API Key，无法撤销。")
        }
    }

    // MARK: 顶栏（状态与删除操作独立，远离底部测试连接）

    private var paneHeader: some View {
        HStack(spacing: Theme.spacing12) {
            IconBadge(
                systemName: isCreatingNew ? "plus" : "network",
                font: Theme.fontBodyMedium,
                foreground: Theme.textSecondary,
                background: Theme.cardControlFill,
                size: Theme.spaceQuickIconSize
            )
            VStack(alignment: .leading, spacing: Theme.spacing2) {
                Text(isCreatingNew ? "新建模型供应商" : draft.displayName)
                    .font(Theme.fontCardTitle)
                    .foregroundStyle(Theme.textPrimary)
                Text("直连你的模型接口，Token 费用自付；密钥仅存本机钥匙串")
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
            }
            Spacer(minLength: Theme.spacing8)
            if isActiveEngine {
                HStack(spacing: Theme.spacing6) {
                    StatusDot(color: Theme.accent, diameter: Theme.spaceLegendDot)
                    Text("当前生效")
                        .font(Theme.fontCaption)
                        .foregroundStyle(Theme.textSecondary)
                }
                .padding(.horizontal, Theme.spacing8)
                .padding(.vertical, Theme.spacing4)
                .background(Theme.cardControlFill, in: Capsule())
            } else if !isCreatingNew {
                Button("设为当前引擎") {
                    advisor.selectActiveProvider(draft.id)
                    advisor.showToast(
                        tone: .success,
                        message: "已将「\(draft.displayName)」设为当前诊断引擎。"
                    )
                }
                .buttonStyle(SecondaryButtonStyle())
            }

            if !isCreatingNew {
                Button {
                    isConfirmingDelete = true
                } label: {
                    Image(systemName: "trash")
                        .font(Theme.fontCaption)
                        .foregroundStyle(isDeleteHovered ? Theme.danger : Theme.textTertiary(for: contrast))
                        .frame(width: Self.headerIconButtonSize, height: Self.headerIconButtonSize)
                        .background(
                            isDeleteHovered ? Theme.danger.opacity(0.08) : Theme.danger.opacity(0),
                            in: RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("删除供应商")
                .accessibilityLabel("删除供应商")
                .onReliableHover { isDeleteHovered = $0 }
            }
        }
        .padding(.horizontal, Theme.spacing24)
        .padding(.vertical, Theme.spacing16)
    }

    // MARK: 第一组 · 名称（仅新建态展示快速预设，避免编辑态误覆盖配置）

    private var identityRow: some View {
        HStack(alignment: .top, spacing: Theme.spacing16) {
            AdvisorFormFieldColumn(title: "显示名称") {
                AdvisorPlainTextWell(placeholder: "例如 OpenRouter 或公司网关", text: $draft.displayName)
            }

            if isCreatingNew {
                AdvisorFormFieldColumn(title: "快速预设") {
                    Menu {
                        ForEach(AIProviderPreset.allCases) { preset in
                            Button {
                                applyPreset(preset)
                            } label: {
                                if draft.preset == preset {
                                    Label(preset.title, systemImage: "checkmark")
                                } else {
                                    Text(preset.title)
                                }
                            }
                        }
                    } label: {
                        AdvisorInputWell {
                            HStack(spacing: Theme.spacing8) {
                                Text(draft.preset.title)
                                    .font(Theme.fontBody)
                                    .foregroundStyle(Theme.textPrimary)
                                Spacer()
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(Theme.fontMicro)
                                    .foregroundStyle(Theme.textTertiary(for: contrast))
                            }
                        }
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                }
                .frame(width: Self.presetWidth)
            }
        }
    }

    // MARK: 第三组 · Base URL 与实时端点预览

    private var endpointSection: some View {
        AdvisorFormFieldColumn(title: "Base URL") {
            VStack(alignment: .leading, spacing: Theme.spacing6) {
                AdvisorPlainTextWell(placeholder: "填写接口根地址（自动规范化 /v1）", text: $draft.baseURL)
                if !draft.resolvedEndpointURL.isEmpty {
                    HStack(spacing: Theme.spacing6) {
                        Text("POST")
                            .font(Theme.fontMicroMono)
                            .foregroundStyle(Theme.textSecondary)
                        Text(draft.resolvedEndpointURL)
                            .font(Theme.fontMicroMono)
                            .foregroundStyle(Theme.textTertiary(for: contrast))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .padding(.horizontal, Theme.spacing4)
                }
            }
        }
    }

    // MARK: 第四组 · API Key（明文显隐切换）与模型名称（中性内嵌拉取）

    private var credentialsAndModelSection: some View {
        VStack(alignment: .leading, spacing: Theme.spacing16) {
            AdvisorFormFieldColumn(title: "API Key", note: "仅存本机钥匙串") {
                AdvisorInputWell {
                    HStack(spacing: Theme.spacing8) {
                        Group {
                            if isAPIKeyVisible {
                                TextField(
                                    draft.preset.requiresAPIKey
                                        ? "输入 API Key"
                                        : "本机服务可留空",
                                    text: $apiKey
                                )
                            } else {
                                SecureField(
                                    draft.preset.requiresAPIKey
                                        ? "输入 API Key"
                                        : "本机服务可留空",
                                    text: $apiKey
                                )
                            }
                        }
                        .textFieldStyle(.plain)
                        .font(Theme.fontBody)
                        .foregroundStyle(Theme.textPrimary)

                        Button {
                            isAPIKeyVisible.toggle()
                        } label: {
                            Image(systemName: isAPIKeyVisible ? "eye.slash" : "eye")
                                .font(Theme.fontCaption)
                                .foregroundStyle(
                                    isEyeHovered ? Theme.textPrimary : Theme.textTertiary(for: contrast)
                                )
                                .frame(width: 24, height: 24)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(isAPIKeyVisible ? "隐藏密钥" : "显示密钥")
                        .accessibilityLabel(isAPIKeyVisible ? "隐藏密钥" : "显示密钥")
                        .onReliableHover { isEyeHovered = $0 }
                    }
                }
            }

            AdvisorFormFieldColumn(title: "模型名称") {
                AdvisorInputWell {
                    HStack(spacing: Theme.spacing8) {
                        TextField("输入或拉取 Model ID", text: $draft.modelID)
                            .textFieldStyle(.plain)
                            .font(Theme.fontBody)
                            .foregroundStyle(Theme.textPrimary)

                        if !fetchedModels.isEmpty {
                            Menu {
                                ForEach(fetchedModels.prefix(40), id: \.self) { model in
                                    Button(model) { draft.modelID = model }
                                }
                            } label: {
                                Text("选择")
                                    .font(Theme.fontCaption)
                                    .foregroundStyle(Theme.accent)
                            }
                            .menuStyle(.button)
                            .buttonStyle(.plain)
                            .fixedSize()
                        }

                        Button {
                            Task { await runFetchModels() }
                        } label: {
                            Text(isFetchingModels ? "拉取中…" : "拉取列表")
                                .font(Theme.fontCaption)
                                .foregroundStyle(
                                    isFetchHovered ? Theme.textPrimary : Theme.textSecondary
                                )
                                .padding(.horizontal, Theme.spacing8)
                                .padding(.vertical, Theme.spacing4)
                                .background(
                                    isFetchHovered ? Theme.cardControlHoverFill : Theme.cardControlFill,
                                    in: Capsule()
                                )
                        }
                        .buttonStyle(.plain)
                        .disabled(isFetchingModels || draft.baseURL.isEmpty)
                        .opacity((isFetchingModels || draft.baseURL.isEmpty) ? Theme.disabledOpacity : 1)
                        .fixedSize()
                        .onReliableHover { isFetchHovered = $0 }
                    }
                }
            }
        }
    }

    // MARK: 第五组 · 可折叠高级参数

    private var advancedSection: some View {
        VStack(alignment: .leading, spacing: Theme.spacing16) {
            Hairline(color: Theme.cardBorder)

            Button {
                if reduceMotion {
                    isAdvancedExpanded.toggle()
                } else {
                    withAnimation(.easeOut(duration: Theme.transitionDuration)) {
                        isAdvancedExpanded.toggle()
                    }
                }
            } label: {
                HStack(spacing: Theme.spacing6) {
                    Image(systemName: "chevron.right")
                        .font(Theme.fontMicro)
                        .foregroundStyle(
                            isAdvancedHeaderHovered
                                ? Theme.textPrimary
                                : Theme.textTertiary(for: contrast)
                        )
                        .rotationEffect(.degrees(isAdvancedExpanded ? 90 : 0))
                    Text("高级参数（可选）")
                        .font(Theme.fontCaption)
                        .foregroundStyle(
                            isAdvancedHeaderHovered
                                ? Theme.textPrimary
                                : Theme.textSecondary
                        )
                    Spacer(minLength: Theme.spacing8)
                    if !isAdvancedExpanded {
                        Text("轻量模型 · 超时 \(draft.timeoutSeconds) 秒 · 请求头")
                            .font(Theme.fontMicro)
                            .foregroundStyle(Theme.textTertiary(for: contrast))
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onReliableHover { isAdvancedHeaderHovered = $0 }

            if isAdvancedExpanded {
                HStack(alignment: .top, spacing: Theme.spacing12) {
                    AdvisorFormFieldColumn(title: "轻量模型") {
                        AdvisorPlainTextWell(placeholder: "用于快速整理与标签", text: $draft.fastModelID)
                    }
                    AdvisorFormFieldColumn(title: "超时秒数") {
                        AdvisorTimeoutControl(timeoutSeconds: $draft.timeoutSeconds)
                    }
                    .frame(width: Self.timeoutWidth)
                }

                AdvisorFormFieldColumn(title: "附加请求头") {
                    HStack(spacing: Theme.spacing12) {
                        AdvisorPlainTextWell(placeholder: "Header 名（如 X-Title）", text: $customHeaderName)
                        AdvisorPlainTextWell(placeholder: "Header 值", text: $customHeaderValue)
                    }
                }
            }
        }
    }

    // MARK: 底栏（左安全测试，右唯一实心主按钮，支持未改动禁用）

    private var paneFooter: some View {
        HStack(spacing: Theme.spacing12) {
            Button(isTesting ? "测试中…" : "测试连接") {
                Task { await runTestConnection() }
            }
            .buttonStyle(SecondaryButtonStyle())
            .disabled(isTesting || draft.baseURL.isEmpty || draft.modelID.isEmpty)

            Spacer(minLength: Theme.spacing8)

            Button("保存配置") {
                saveProvider()
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(!canSave)
        }
        .padding(.horizontal, Theme.spacing24)
        .padding(.vertical, Theme.spacing16)
    }

    private func applyPreset(_ preset: AIProviderPreset) {
        var next = AIProviderConfig.fromPreset(preset)
        next.id = draft.id
        draft = next
        let first = next.extraHeaders.first
        customHeaderName = first?.key ?? ""
        customHeaderValue = first?.value ?? ""
        advisor.dismissToast()
    }

    private func assembledDraft() -> AIProviderConfig {
        var result = draft
        let key = customHeaderName.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = customHeaderValue.trimmingCharacters(in: .whitespacesAndNewlines)
        result.extraHeaders = (!key.isEmpty && !value.isEmpty) ? [key: value] : [:]
        return result
    }

    private func runTestConnection() async {
        isTesting = true
        let result = await advisor.testConnection(provider: assembledDraft(), apiKey: apiKey)
        advisor.showToast(
            tone: result.isSuccess ? .success : .danger,
            message: result.message
        )
        isTesting = false
    }

    private func runFetchModels() async {
        isFetchingModels = true
        do {
            fetchedModels = try await advisor.fetchModels(provider: assembledDraft(), apiKey: apiKey)
            if draft.modelID.isEmpty, let first = fetchedModels.first {
                draft.modelID = first
            }
            advisor.showToast(tone: .success, message: "已拉取 \(fetchedModels.count) 个可用模型。")
        } catch {
            advisor.showToast(tone: .danger, message: error.localizedDescription)
        }
        isFetchingModels = false
    }

    private func saveProvider() {
        do {
            let assembled = assembledDraft()
            try advisor.saveProvider(assembled, apiKey: apiKey)
            savedProvider = assembled
            savedAPIKey = apiKey
            advisor.showToast(tone: .success, message: "配置已保存，密钥已安全存入本机钥匙串。")
        } catch {
            advisor.showToast(tone: .danger, message: error.localizedDescription)
        }
    }
}
