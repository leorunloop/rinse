import RinseContract
import SwiftUI

/// 供应商管理二级子页右侧编辑面板：严格遵循 Rinse 暖纸白瓷语言，摒弃原生灰框与拉宽下拉框。
struct AdvisorProviderEditorPane: View {
    private static let presetWidth: CGFloat = 200
    private static let timeoutWidth: CGFloat = 148

    @Bindable var advisor: AdvisorViewModel
    @State private var draft: AIProviderConfig
    @State private var apiKey: String
    @State private var customHeaderName = ""
    @State private var customHeaderValue = ""
    @State private var fetchedModels: [String] = []
    @State private var isFetchingModels = false
    @State private var isTesting = false

    private let isCreatingNew: Bool
    @Environment(\.colorSchemeContrast) private var contrast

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
        if let first = initialProvider.extraHeaders.first {
            _customHeaderName = State(initialValue: first.key)
            _customHeaderValue = State(initialValue: first.value)
        }
    }

    private var isActiveEngine: Bool {
        !isCreatingNew && advisor.config.activeProviderID == draft.id
    }

    var body: some View {
        BentoCard(padding: 0, isInteractive: false) {
            VStack(spacing: 0) {
                paneHeader
                Hairline(color: Theme.borderSubtle)

                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: Theme.spacing20) {
                        identityRow
                        AdvisorFormFieldColumn(title: "协议方言") {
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
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                Hairline(color: Theme.borderSubtle)
                paneFooter
            }
        }
    }

    // MARK: 顶栏

    private var paneHeader: some View {
        HStack(spacing: Theme.spacing12) {
            IconBadge(
                systemName: isCreatingNew ? "plus" : "network",
                font: Theme.fontBodyMedium,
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
                StatusBadge(
                    title: "当前生效",
                    foreground: Theme.accent,
                    background: Theme.accentSubtle,
                    horizontalPadding: Theme.spacing12
                )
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
        }
        .padding(.horizontal, Theme.spacing24)
        .padding(.vertical, Theme.spacing16)
    }

    // MARK: 第一组 · 名称与模板预设（双列平衡）

    private var identityRow: some View {
        HStack(alignment: .top, spacing: Theme.spacing16) {
            AdvisorFormFieldColumn(title: "显示名称") {
                AdvisorPlainTextWell(placeholder: "例如 OpenRouter 或公司网关", text: $draft.displayName)
            }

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

    // MARK: 第三组 · Base URL 与实时端点预览

    private var endpointSection: some View {
        AdvisorFormFieldColumn(title: "Base URL") {
            VStack(alignment: .leading, spacing: Theme.spacing6) {
                AdvisorPlainTextWell(placeholder: "填写接口根地址（自动规范化 /v1）", text: $draft.baseURL)
                if !draft.resolvedEndpointURL.isEmpty {
                    HStack(spacing: Theme.spacing6) {
                        Text("POST")
                            .font(Theme.fontMicroMono)
                            .foregroundStyle(Theme.accent)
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

    // MARK: 第四组 · API Key 与模型名称（内嵌操作，齐边对齐）

    private var credentialsAndModelSection: some View {
        VStack(alignment: .leading, spacing: Theme.spacing16) {
            AdvisorFormFieldColumn(title: "API Key") {
                AdvisorInputWell {
                    HStack(spacing: Theme.spacing8) {
                        SecureField(
                            draft.preset.requiresAPIKey
                                ? "输入 API Key（直写本机钥匙串）"
                                : "本机服务可留空",
                            text: $apiKey
                        )
                        .textFieldStyle(.plain)
                        .font(Theme.fontBody)
                        .foregroundStyle(Theme.textPrimary)

                        HStack(spacing: Theme.spacing4) {
                            Image(systemName: "lock.fill")
                            Text("钥匙串")
                        }
                        .font(Theme.fontMicro)
                        .foregroundStyle(Theme.textTertiary(for: contrast))
                        .padding(.horizontal, Theme.spacing8)
                        .padding(.vertical, Theme.spacing4)
                        .background(Theme.surfaceRaised, in: Capsule())
                        .fixedSize()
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

                        Button(isFetchingModels ? "拉取中…" : "拉取列表") {
                            Task { await runFetchModels() }
                        }
                        .buttonStyle(TintedPillButtonStyle(font: Theme.fontCaption))
                        .disabled(isFetchingModels || draft.baseURL.isEmpty)
                        .fixedSize()
                    }
                }
            }
        }
    }

    // MARK: 第五组 · 可选高级参数（直接平铺，零额外折叠点击）

    private var advancedSection: some View {
        VStack(alignment: .leading, spacing: Theme.spacing16) {
            Hairline(color: Theme.borderSubtle)

            Text("高级参数（可选）")
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textTertiary(for: contrast))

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

    // MARK: 底栏与提交逻辑

    private var paneFooter: some View {
        HStack(spacing: Theme.spacing12) {
            Button(isTesting ? "测试中…" : "测试连接") {
                Task { await runTestConnection() }
            }
            .buttonStyle(SecondaryButtonStyle())
            .disabled(isTesting || draft.baseURL.isEmpty || draft.modelID.isEmpty)

            if !isCreatingNew {
                Button("删除供应商") {
                    advisor.deleteProvider(id: draft.id)
                }
                .buttonStyle(TextButtonStyle(tint: Theme.danger))
            }

            Spacer(minLength: Theme.spacing8)

            Button("保存配置") {
                saveProvider()
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(draft.baseURL.trimmingCharacters(in: .whitespaces).isEmpty)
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
            try advisor.saveProvider(assembledDraft(), apiKey: apiKey)
            advisor.showToast(tone: .success, message: "配置已保存，密钥已安全存入本机钥匙串。")
        } catch {
            advisor.showToast(tone: .danger, message: error.localizedDescription)
        }
    }
}
