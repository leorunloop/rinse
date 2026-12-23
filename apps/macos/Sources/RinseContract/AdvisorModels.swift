import Foundation

/// AI 模型接入轨道。
package enum AIProviderKind: String, Codable, Equatable, Sendable {
    /// 内置离线启发式兜底，零网络请求。
    case offlineHeuristic = "offline_heuristic"
    /// 主流官方直连模板（OpenAI / Anthropic / Gemini / DeepSeek 等）。
    case officialDirect = "official_direct"
    /// 自定义兼容供应商（OpenRouter / 硅基流动 / OneAPI / 私有网关等）。
    case customCompatible = "custom_compatible"
    /// 本机离线推理服务（Ollama / LM Studio / MLX 等回环地址）。
    case localOnDevice = "local_on_device"
}

/// 远程模型接口协议方言。
package enum AIProtocolDialect: String, Codable, CaseIterable, Equatable, Sendable {
    /// OpenAI Chat Completions 协议（`/chat/completions`）。
    case openAIChat = "openai_chat"
    /// OpenAI Responses 协议（`/responses`）。
    case openAIResponses = "openai_responses"
    /// Anthropic Messages 协议（`/messages`）。
    case anthropicMessages = "anthropic_messages"

    /// 面向界面展示的协议名称。
    package var title: String {
        switch self {
        case .openAIChat: "OpenAI Chat"
        case .openAIResponses: "OpenAI Responses"
        case .anthropicMessages: "Anthropic Messages"
        }
    }

    /// 协议对应的标准端点后缀。
    package var endpointPath: String {
        switch self {
        case .openAIChat: "/chat/completions"
        case .openAIResponses: "/responses"
        case .anthropicMessages: "/messages"
        }
    }
}

/// 快速填充用的常见供应商预设。
package enum AIProviderPreset: String, Codable, CaseIterable, Identifiable, Sendable {
    /// OpenAI 官方直连。
    case openAI = "openai"
    /// Anthropic 官方直连。
    case anthropic = "anthropic"
    /// Google Gemini OpenAI 兼容端点。
    case gemini = "gemini"
    /// DeepSeek 官方直连。
    case deepSeek = "deepseek"
    /// OpenRouter 聚合网关。
    case openRouter = "openrouter"
    /// 本机 Ollama 服务。
    case ollama = "ollama"
    /// 完全自定义兼容供应商。
    case custom = "custom"

    /// 唯一标识。
    package var id: String { rawValue }

    /// 预设芯片展示名。
    package var title: String {
        switch self {
        case .openAI: "OpenAI"
        case .anthropic: "Anthropic"
        case .gemini: "Gemini"
        case .deepSeek: "DeepSeek"
        case .openRouter: "OpenRouter"
        case .ollama: "Ollama"
        case .custom: "自定义"
        }
    }

    /// 默认接入轨道。
    package var defaultKind: AIProviderKind {
        switch self {
        case .openAI, .anthropic, .gemini, .deepSeek: .officialDirect
        case .openRouter, .custom: .customCompatible
        case .ollama: .localOnDevice
        }
    }

    /// 默认协议方言。
    package var defaultDialect: AIProtocolDialect {
        switch self {
        case .anthropic: .anthropicMessages
        case .openAI, .gemini, .deepSeek, .openRouter, .ollama, .custom: .openAIChat
        }
    }

    /// 预设默认接口根地址。
    package var defaultBaseURL: String {
        switch self {
        case .openAI: Self.makeURL(scheme: "https", host: "api.openai.com", path: "/v1")
        case .anthropic: Self.makeURL(scheme: "https", host: "api.anthropic.com", path: "/v1")
        case .gemini:
            Self.makeURL(
                scheme: "https",
                host: "generativelanguage.googleapis.com",
                path: "/v1beta/openai"
            )
        case .deepSeek: Self.makeURL(scheme: "https", host: "api.deepseek.com", path: "/v1")
        case .openRouter: Self.makeURL(scheme: "https", host: "openrouter.ai", path: "/api/v1")
        case .ollama: Self.makeURL(scheme: "http", host: "127.0.0.1", port: 11_434, path: "/v1")
        case .custom: ""
        }
    }

    /// 预设推荐默认模型名。
    package var defaultModelID: String {
        switch self {
        case .openAI: "gpt-4.1-mini"
        case .anthropic: "claude-sonnet-4-20250514"
        case .gemini: "gemini-2.5-flash"
        case .deepSeek: "deepseek-chat"
        case .openRouter: "anthropic/claude-sonnet-4"
        case .ollama: "qwen2.5:14b"
        case .custom: ""
        }
    }

    /// 该预设是否要求用户提供 API Key（本机 Ollama 允许留空）。
    package var requiresAPIKey: Bool {
        self != .ollama
    }

    private static func makeURL(
        scheme: String,
        host: String,
        port: Int? = nil,
        path: String
    ) -> String {
        var components = URLComponents()
        components.scheme = scheme
        components.host = host
        components.port = port
        components.path = path
        return components.string ?? ""
    }
}

/// 单个模型供应商的非敏感配置（API Key 另存于 macOS 钥匙串）。
package struct AIProviderConfig: Codable, Equatable, Identifiable, Sendable {
    /// 供应商稳定唯一标识，同时用作钥匙串账户键。
    package var id: String
    /// 接入轨道。
    package var kind: AIProviderKind
    /// 来源预设。
    package var preset: AIProviderPreset
    /// 面向界面展示的名称。
    package var displayName: String
    /// 接口基础地址（支持带或不带 `/v1`）。
    package var baseURL: String
    /// 请求协议方言。
    package var protocolDialect: AIProtocolDialect
    /// 主诊断模型标识。
    package var modelID: String
    /// 可选轻量模型标识（用于快速标签与整理）。
    package var fastModelID: String
    /// 附加 HTTP 请求头（仅存非敏感头，如 `X-Title`）。
    package var extraHeaders: [String: String]
    /// 单次请求超时（秒）。
    package var timeoutSeconds: Int

    package init(
        id: String = UUID().uuidString.lowercased(),
        kind: AIProviderKind = .customCompatible,
        preset: AIProviderPreset = .custom,
        displayName: String = "",
        baseURL: String = "",
        protocolDialect: AIProtocolDialect = .openAIChat,
        modelID: String = "",
        fastModelID: String = "",
        extraHeaders: [String: String] = [:],
        timeoutSeconds: Int = 45
    ) {
        self.id = id
        self.kind = kind
        self.preset = preset
        self.displayName = displayName
        self.baseURL = baseURL
        self.protocolDialect = protocolDialect
        self.modelID = modelID
        self.fastModelID = fastModelID
        self.extraHeaders = extraHeaders
        self.timeoutSeconds = timeoutSeconds
    }

    /// 由预设构造一份可直接编辑的新供应商草稿。
    package static func fromPreset(_ preset: AIProviderPreset) -> AIProviderConfig {
        AIProviderConfig(
            kind: preset.defaultKind,
            preset: preset,
            displayName: preset == .custom ? "自定义供应商" : preset.title,
            baseURL: preset.defaultBaseURL,
            protocolDialect: preset.defaultDialect,
            modelID: preset.defaultModelID,
            extraHeaders: preset == .openRouter ? ["X-Title": "Rinse"] : [:],
            timeoutSeconds: preset == .ollama ? 60 : 45
        )
    }

    /// 幂等规范化后的最终请求端点地址，供设置窗实时预览与请求发包共用。
    package var resolvedEndpointURL: String {
        Self.resolveEndpoint(baseURL: baseURL, dialect: protocolDialect)
    }

    /// 规范化后的 `/models` 拉取地址。
    package var resolvedModelsURL: String {
        let root = Self.normalizedAPIRoot(from: baseURL)
        return root.isEmpty ? "" : "\(root)/models"
    }

    /// 按协议方言幂等拼接最终请求端点，避免出现 `/v1/v1` 或重复后缀。
    package static func resolveEndpoint(baseURL: String, dialect: AIProtocolDialect) -> String {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let stripped = trimmed.hasSuffix("/") ? String(trimmed.dropLast()) : trimmed
        let suffix = dialect.endpointPath
        if stripped.hasSuffix(suffix) {
            return stripped
        }
        return "\(normalizedAPIRoot(from: stripped))\(suffix)"
    }

    /// 计算带版本段的 API 根路径（已有 `/v1`、`/v1beta` 等版本段时不再重复追加）。
    package static func normalizedAPIRoot(from raw: String) -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        guard !trimmed.isEmpty else { return "" }
        for suffix in AIProtocolDialect.allCases.map(\.endpointPath) where trimmed.hasSuffix(suffix) {
            trimmed.removeLast(suffix.count)
        }
        if trimmed.hasSuffix("/v1") || trimmed.contains("/v1/") || trimmed.contains("/v1beta") {
            return trimmed
        }
        return "\(trimmed)/v1"
    }
}

/// 顾问隐私与安全护栏偏好。
package struct AIPrivacyConfig: Codable, Equatable, Sendable {
    /// 将真实主目录前缀替换为 `~`。
    package var maskHomePath: Bool
    /// 发送远程请求前先弹出脱敏载荷预览。
    package var previewPayloadBeforeSend: Bool
    /// 允许在诊断摘要中附带近期 `.ips` 崩溃日志头部信息。
    package var includeCrashLogHeaders: Bool

    package init(
        maskHomePath: Bool = true,
        previewPayloadBeforeSend: Bool = false,
        includeCrashLogHeaders: Bool = false
    ) {
        self.maskHomePath = maskHomePath
        self.previewPayloadBeforeSend = previewPayloadBeforeSend
        self.includeCrashLogHeaders = includeCrashLogHeaders
    }
}

/// 持久化于 `ai-config.json` 的全部非敏感顾问配置。
package struct AdvisorConfig: Codable, Equatable, Sendable {
    /// 内置离线启发式引擎的固定标识。
    package static let offlineProviderID = "offline-heuristic"
    /// 配置 schema 版本号。
    package var schemaVersion: Int
    /// 当前启用的唯一引擎标识（`offline-heuristic` 或某供应商 `id`）。
    package var activeProviderID: String
    /// 已配置的用户供应商列表。
    package var providers: [AIProviderConfig]
    /// 隐私与安全护栏设置。
    package var privacy: AIPrivacyConfig
    /// 是否启用只读 MCP 外部接入提示（预留）。
    package var mcpReadOnlyEnabled: Bool

    package init(
        schemaVersion: Int = 1,
        activeProviderID: String = AdvisorConfig.offlineProviderID,
        providers: [AIProviderConfig] = [],
        privacy: AIPrivacyConfig = .init(),
        mcpReadOnlyEnabled: Bool = false
    ) {
        self.schemaVersion = schemaVersion
        self.activeProviderID = activeProviderID
        self.providers = providers
        self.privacy = privacy
        self.mcpReadOnlyEnabled = mcpReadOnlyEnabled
    }

    /// 零配置安全默认态：仅离线规则。
    package static let `default` = AdvisorConfig()

    /// 当前激活的远程或本机供应商；使用内置离线规则时返回 `nil`。
    package var activeProvider: AIProviderConfig? {
        guard activeProviderID != Self.offlineProviderID else { return nil }
        return providers.first { $0.id == activeProviderID }
    }

    /// 当前引擎的简短展示名。
    package var activeEngineLabel: String {
        guard let provider = activeProvider else { return "仅离线规则（默认）" }
        let model = provider.modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        return model.isEmpty ? provider.displayName : "\(provider.displayName) · \(model)"
    }
}

/// 顾问入口页的预设诊断场景。
package struct AdvisorScenario: Identifiable, Equatable, Sendable {
    /// 唯一标识。
    package let id: String
    /// 卡片行主标题。
    package let title: String
    /// 卡片行右侧说明。
    package let detail: String
    /// SF Symbol 图标名。
    package let symbol: String
    /// 触发诊断时提交给引擎的自然语言查询。
    package let prompt: String
    /// 所属分组（症状诊断 / 专项决策）。
    package let group: Group

    /// 场景分组。
    package enum Group: String, Equatable, Sendable {
        /// 左卡：按症状诊断。
        case symptom
        /// 右卡：专项决策与整理。
        case specialty
    }

    package init(
        id: String,
        title: String,
        detail: String,
        symbol: String,
        prompt: String,
        group: Group
    ) {
        self.id = id
        self.title = title
        self.detail = detail
        self.symbol = symbol
        self.prompt = prompt
        self.group = group
    }
}

/// 顾问单条提案允许执行的受控动作类型。
package enum AdvisorActionKind: String, Codable, Equatable, Sendable {
    /// 建议移入废纸篓（经由 Rinse 既有安全写路径）。
    case trashPath = "trash_path"
    /// 建议加入全局排除列表（如受保护或含未提交改动的目录）。
    case addExclusion = "add_exclusion"
    /// 非删除类系统设置或人工排查指引。
    case manualGuidance = "manual_guidance"
    /// 引导前往「空间」页深度透视。
    case openSpace = "open_space"
    /// 引导前往「卸载」页处理孤立残留。
    case openUninstall = "open_uninstall"
}

/// 经本地护栏校验后的单条顾问建议。
package struct AdvisorProposal: Identifiable, Codable, Equatable, Sendable {
    /// 提案唯一标识。
    package let id: String
    /// 列表行主标题（路径或行动名称）。
    package let title: String
    /// 对应绝对路径（已展开，仅供本地护栏与 Finder 使用；非路径建议为 `nil`）。
    package let path: String?
    /// 涉及体积字节数（非体积类建议为 0）。
    package let sizeBytes: UInt64
    /// 受控动作枚举。
    package let actionKind: AdvisorActionKind
    /// 右侧定宽徽标文案（如「安全」「Git 保护」「建议」）。
    package let riskLabel: String
    /// 是否属于谨慎/警示类（采用琥珀色徽标）。
    package let isCaution: Bool
    /// 是否被本地护栏禁止直接勾选清理。
    package let isProtected: Bool
    /// 进入结果页时是否默认勾选。
    package let isSelectedByDefault: Bool
    /// 最近访问或活跃状态说明。
    package let lastAccessedText: String
    /// 来源归属说明。
    package let sourceText: String
    /// 本地安全护栏核验结论。
    package let guardStatusText: String
    /// 右侧检查器展示的 AI 决策依据说明。
    package let rationale: String

    package init(
        id: String = UUID().uuidString.lowercased(),
        title: String,
        path: String? = nil,
        sizeBytes: UInt64 = 0,
        actionKind: AdvisorActionKind,
        riskLabel: String,
        isCaution: Bool = false,
        isProtected: Bool = false,
        isSelectedByDefault: Bool = false,
        lastAccessedText: String = "—",
        sourceText: String = "系统只读采样",
        guardStatusText: String = "已过本地护栏校验",
        rationale: String
    ) {
        self.id = id
        self.title = title
        self.path = path
        self.sizeBytes = sizeBytes
        self.actionKind = actionKind
        self.riskLabel = riskLabel
        self.isCaution = isCaution
        self.isProtected = isProtected
        self.isSelectedByDefault = isSelectedByDefault
        self.lastAccessedText = lastAccessedText
        self.sourceText = sourceText
        self.guardStatusText = guardStatusText
        self.rationale = rationale
    }
}

/// 诊断摘要顶部分段条的一个归因切片。
package struct AdvisorAttributionSlice: Identifiable, Codable, Equatable, Sendable {
    /// 切片唯一标识。
    package let id: String
    /// 归因类目名称。
    package let title: String
    /// 占用字节数。
    package let bytes: UInt64

    package init(id: String, title: String, bytes: UInt64) {
        self.id = id
        self.title = title
        self.bytes = bytes
    }
}

/// 一次顾问诊断的完整输出。
package struct AdvisorDiagnosisResult: Equatable, Sendable {
    /// 用户本次提交的问题或症状标题。
    package let query: String
    /// 实际执行本次诊断的引擎名称。
    package let providerLabel: String
    /// 经护栏校验后可安全处理的体积字节数。
    package let reclaimableBytes: UInt64
    /// 本次归因覆盖的总体积字节数。
    package let totalAttributedBytes: UInt64
    /// 精炼主结论说明。
    package let summary: String
    /// 顶部分段归因切片。
    package let slices: [AdvisorAttributionSlice]
    /// 护栏校验后的行动建议列表。
    package let proposals: [AdvisorProposal]
    /// 本次脱敏发送（或离线消费）的 JSON 摘要，供用户随时核验。
    package let redactedPayloadJSON: String
    /// 生成时间。
    package let generatedAt: Date

    package init(
        query: String,
        providerLabel: String,
        reclaimableBytes: UInt64,
        totalAttributedBytes: UInt64,
        summary: String,
        slices: [AdvisorAttributionSlice],
        proposals: [AdvisorProposal],
        redactedPayloadJSON: String,
        generatedAt: Date = Date()
    ) {
        self.query = query
        self.providerLabel = providerLabel
        self.reclaimableBytes = reclaimableBytes
        self.totalAttributedBytes = totalAttributedBytes
        self.summary = summary
        self.slices = slices
        self.proposals = proposals
        self.redactedPayloadJSON = redactedPayloadJSON
        self.generatedAt = generatedAt
    }
}

/// 供应商连通性测试结果。
package struct AIConnectionTestResult: Equatable, Sendable {
    /// 是否测试通过。
    package let isSuccess: Bool
    /// 往返延迟（毫秒）；失败时为 `nil`。
    package let latencyMs: Int?
    /// 给人看的状态说明。
    package let message: String

    package init(isSuccess: Bool, latencyMs: Int? = nil, message: String) {
        self.isSuccess = isSuccess
        self.latencyMs = latencyMs
        self.message = message
    }
}
