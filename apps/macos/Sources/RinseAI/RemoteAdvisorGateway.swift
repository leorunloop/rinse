import Foundation
import RinseContract

/// 远程与本机兼容模型的统一网络网关实现。
///
/// 支持 `openai_chat`、`openai_responses`、`anthropic_messages` 三类协议方言，
/// 并对模型返回的结构化提案执行确定性本地安全护栏校验（路径白名单、主目录边界、排除列表拦截）。
package struct RemoteAdvisorGateway: AdvisorGateway {
    /// 网关错误类型，所有文案均面向用户可读。
    package enum GatewayError: LocalizedError {
        /// 接口地址为空或格式无效。
        case invalidURL(String)
        /// 缺少必需的 API Key。
        case missingAPIKey
        /// 缺少模型标识。
        case missingModelID
        /// 服务端返回非 2xx 状态码。
        case httpStatus(Int, String)
        /// 无法从响应体解析出有效文本。
        case invalidResponse(String)

        package var errorDescription: String? {
            switch self {
            case .invalidURL(let raw):
                "接口地址无效：\(raw.isEmpty ? "不能为空" : raw)"
            case .missingAPIKey:
                "未配置 API Key，请先在设置中填写并保存到本机钥匙串。"
            case .missingModelID:
                "未填写模型名称，请先选择或输入 Model ID。"
            case .httpStatus(let code, let detail):
                Self.humanReadableHTTPMessage(code: code, detail: detail)
            case .invalidResponse(let detail):
                "模型响应格式无法解析：\(detail)"
            }
        }

        private static func humanReadableHTTPMessage(code: Int, detail: String) -> String {
            switch code {
            case 401, 403: "鉴权失败（HTTP \(code)）：请检查 API Key 是否有效或具备对应权限。"
            case 404: "接口或模型不存在（HTTP 404）：请核对 Base URL 协议路径与模型名称。"
            case 429: "请求触发限流或额度不足（HTTP 429）：请稍后重试或检查供应商账户余额。"
            case 500...599: "模型服务端暂时异常（HTTP \(code)）：\(detail)"
            default: "请求失败（HTTP \(code)）：\(detail)"
            }
        }
    }

    private let session: URLSession

    package init(session: URLSession = .shared) {
        self.session = session
    }

    package func testConnection(
        provider: AIProviderConfig,
        apiKey: String?
    ) async -> AIConnectionTestResult {
        let startedAt = ContinuousClock.now
        do {
            let reply = try await sendCompletion(
                systemPrompt: "你是连通性探针，请只回复 OK。",
                userPrompt: "ping",
                provider: provider,
                apiKey: apiKey,
                maxTokens: 16
            )
            let elapsed = ContinuousClock.now - startedAt
            let ms =
                Int(elapsed.components.seconds * 1_000)
                + Int(elapsed.components.attoseconds / 1_000_000_000_000_000)
            let clean = reply.trimmingCharacters(in: .whitespacesAndNewlines)
            let suffix = clean.isEmpty ? "响应正常" : "模型响应正常"
            return AIConnectionTestResult(
                isSuccess: true,
                latencyMs: max(1, ms),
                message: "连接成功 · 延迟 \(max(1, ms)) ms · \(suffix)"
            )
        } catch {
            return AIConnectionTestResult(
                isSuccess: false,
                latencyMs: nil,
                message: error.localizedDescription
            )
        }
    }

    package func fetchModels(
        provider: AIProviderConfig,
        apiKey: String?
    ) async throws -> [String] {
        let rawURL = provider.resolvedModelsURL
        guard let url = URL(string: rawURL), !rawURL.isEmpty else {
            throw GatewayError.invalidURL(provider.baseURL)
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = TimeInterval(min(provider.timeoutSeconds, 20))
        applyAuthHeaders(to: &request, provider: provider, apiKey: apiKey)

        let (data, response) = try await session.data(for: request)
        try ensureHTTP2xx(response: response, data: data)

        struct ModelsEnvelope: Decodable {
            struct Item: Decodable { let id: String }
            let data: [Item]?
        }
        if let decoded = try? JSONDecoder().decode(ModelsEnvelope.self, from: data),
            let items = decoded.data
        {
            return items.map(\.id).sorted()
        }
        throw GatewayError.invalidResponse("该供应商未返回标准 /models 列表，请直接手动输入模型名称。")
    }

    package func diagnose(
        query: String,
        packet: AdvisorContextPacket,
        homePath: String,
        provider: AIProviderConfig?,
        apiKey: String?
    ) async throws -> AdvisorDiagnosisResult {
        guard let provider else {
            return OfflineAdvisorEngine.diagnose(query: query, packet: packet, homePath: homePath)
        }

        let payloadJSON = packet.prettyPrintedJSON()
        let systemPrompt = Self.diagnosisSystemPrompt
        let userPrompt = "用户问题：\(query)\n\n脱敏系统上下文 JSON：\n\(payloadJSON)"

        let rawText = try await sendCompletion(
            systemPrompt: systemPrompt,
            userPrompt: userPrompt,
            provider: provider,
            apiKey: apiKey,
            maxTokens: 1_400
        )

        let parsed = parseDiagnosisJSON(
            from: rawText,
            query: query,
            packet: packet,
            homePath: homePath,
            providerLabel: provider.modelID.isEmpty
                ? provider.displayName
                : "\(provider.displayName) · \(provider.modelID)",
            redactedPayloadJSON: payloadJSON
        )
        return parsed
    }

    package func analyzeSpace(
        packet: SpaceAnalysisPacket,
        provider: AIProviderConfig?,
        apiKey: String?
    ) async throws -> [SpaceEntryVerdict] {
        guard let provider else {
            return SpaceAnalyzer.analyzeOffline(packet: packet)
        }
        let userPrompt = "请分析以下脱敏空间上下文 JSON 并给出每项处置建议：\n\(packet.compactJSON())"
        let maxTokens = max(600, min(4_096, packet.items.count * 120 + 240))
        let rawText = try await sendCompletion(
            systemPrompt: SpaceAnalyzer.systemPrompt,
            userPrompt: userPrompt,
            provider: provider,
            apiKey: apiKey,
            maxTokens: maxTokens
        )
        return try SpaceAnalyzer.parseAndGuard(rawText: rawText, packet: packet)
    }

    package func analyzeDuplicates(
        packet: SpaceDuplicateAnalysisPacket,
        provider: AIProviderConfig?,
        apiKey: String?
    ) async throws -> [SpaceDuplicateGroupVerdict] {
        guard let provider else {
            return SpaceDuplicateAnalyzer.analyzeOffline(packet: packet)
        }
        let userPrompt = "请分析以下脱敏重复文件组 JSON 并给出每组处置建议：\n\(packet.compactJSON())"
        let maxTokens = max(600, min(4_096, packet.groups.count * 120 + 240))
        let rawText = try await sendCompletion(
            systemPrompt: SpaceDuplicateAnalyzer.systemPrompt,
            userPrompt: userPrompt,
            provider: provider,
            apiKey: apiKey,
            maxTokens: maxTokens
        )
        return try SpaceDuplicateAnalyzer.parseAndGuard(rawText: rawText, packet: packet)
    }

    // MARK: 请求发包与协议方言

    func sendCompletion(
        systemPrompt: String,
        userPrompt: String,
        provider: AIProviderConfig,
        apiKey: String?,
        maxTokens: Int
    ) async throws -> String {
        let model = provider.modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty else { throw GatewayError.missingModelID }
        if provider.preset.requiresAPIKey,
            (apiKey ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
            throw GatewayError.missingAPIKey
        }
        let rawURL = provider.resolvedEndpointURL
        guard let url = URL(string: rawURL), !rawURL.isEmpty else {
            throw GatewayError.invalidURL(provider.baseURL)
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = TimeInterval(provider.timeoutSeconds)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream, application/json", forHTTPHeaderField: "Accept")
        applyAuthHeaders(to: &request, provider: provider, apiKey: apiKey)

        let bodyObject = buildRequestBody(
            dialect: provider.protocolDialect,
            model: model,
            systemPrompt: systemPrompt,
            userPrompt: userPrompt,
            maxTokens: maxTokens
        )
        request.httpBody = try JSONSerialization.data(withJSONObject: bodyObject)

        let (data, response) = try await session.data(for: request)
        try ensureHTTP2xx(response: response, data: data)
        return try AdvisorStreamParser.extractContent(
            from: data,
            response: response,
            dialect: provider.protocolDialect
        )
    }

    private func applyAuthHeaders(
        to request: inout URLRequest,
        provider: AIProviderConfig,
        apiKey: String?
    ) {
        let trimmedKey = (apiKey ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        switch provider.protocolDialect {
        case .openAIChat, .openAIResponses:
            if !trimmedKey.isEmpty {
                request.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
            }
        case .anthropicMessages:
            if !trimmedKey.isEmpty {
                request.setValue(trimmedKey, forHTTPHeaderField: "x-api-key")
            }
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        }
        for (header, value) in provider.extraHeaders where !header.isEmpty && !value.isEmpty {
            request.setValue(value, forHTTPHeaderField: header)
        }
    }

    private func buildRequestBody(
        dialect: AIProtocolDialect,
        model: String,
        systemPrompt: String,
        userPrompt: String,
        maxTokens: Int
    ) -> [String: Any] {
        switch dialect {
        case .openAIChat:
            return [
                "model": model,
                "stream": true,
                "temperature": 0.2,
                "max_tokens": maxTokens,
                "messages": [
                    ["role": "system", "content": systemPrompt],
                    ["role": "user", "content": userPrompt],
                ],
            ]
        case .openAIResponses:
            return [
                "model": model,
                "stream": true,
                "instructions": systemPrompt,
                "input": userPrompt,
                "max_output_tokens": maxTokens,
            ]
        case .anthropicMessages:
            return [
                "model": model,
                "stream": true,
                "max_tokens": maxTokens,
                "system": systemPrompt,
                "messages": [
                    ["role": "user", "content": userPrompt]
                ],
            ]
        }
    }

    private func ensureHTTP2xx(response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else {
            throw GatewayError.invalidResponse("未收到有效 HTTP 响应。")
        }
        guard (200...299).contains(http.statusCode) else {
            let preview = String(data: data.prefix(240), encoding: .utf8) ?? ""
            throw GatewayError.httpStatus(http.statusCode, preview)
        }
    }

    // MARK: 结构化解析与确定性本地护栏校验

    private static let diagnosisSystemPrompt = """
        你是 macOS 维护工具 Rinse 的本地诊断顾问。请仅依据提供的脱敏 JSON 上下文分析问题，严禁编造不存在的路径或命令。
        请只返回一个合法 JSON 对象（不要额外 markdown 解释），结构如下：
        {
          "summary": "两句以内的中文核心归因结论",
          "proposals": [
            {
              "title": "路径（须原样引用上下文 displayPath）或简洁行动标题",
              "action_kind": "trash_path | add_exclusion | manual_guidance | open_space | open_uninstall",
              "size_bytes": 0,
              "is_caution": false,
              "risk_label": "安全 | 谨慎 | 建议",
              "source_text": "来源说明",
              "rationale": "一句清晰的中文决策依据与删除后果说明"
            }
          ]
        }
        """

    private func parseDiagnosisJSON(
        from rawText: String,
        query: String,
        packet: AdvisorContextPacket,
        homePath: String,
        providerLabel: String,
        redactedPayloadJSON: String
    ) -> AdvisorDiagnosisResult {
        let jsonText = Self.extractJSONObject(from: rawText)
        guard let data = jsonText.data(using: .utf8),
            let envelope = try? JSONDecoder().decode(LLMDiagnosisEnvelope.self, from: data)
        else {
            let fallback = OfflineAdvisorEngine.diagnose(
                query: query,
                packet: packet,
                homePath: homePath
            )
            let cleanedText = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
            return AdvisorDiagnosisResult(
                query: query,
                providerLabel: providerLabel,
                reclaimableBytes: fallback.reclaimableBytes,
                totalAttributedBytes: fallback.totalAttributedBytes,
                summary: cleanedText.isEmpty ? fallback.summary : String(cleanedText.prefix(240)),
                slices: fallback.slices,
                proposals: fallback.proposals,
                redactedPayloadJSON: redactedPayloadJSON
            )
        }

        let normalizedHome = homePath.hasSuffix("/") ? String(homePath.dropLast()) : homePath
        let knownByPath = Dictionary(
            packet.topFindings.map { ($0.displayPath, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        let validated = envelope.proposals.prefix(8).map { item in
            validateProposal(
                item,
                knownByPath: knownByPath,
                excludedPaths: packet.excludedPaths,
                normalizedHome: normalizedHome
            )
        }
        let reclaimable =
            validated
            .filter { $0.actionKind == .trashPath && !$0.isProtected }
            .reduce(UInt64(0)) { $0 + $1.sizeBytes }
        let slices = validated.compactMap { proposal -> AdvisorAttributionSlice? in
            guard proposal.sizeBytes > 0 else { return nil }
            return AdvisorAttributionSlice(
                id: proposal.id,
                title: proposal.sourceText,
                bytes: proposal.sizeBytes
            )
        }
        let totalAttributed = max(reclaimable, slices.reduce(UInt64(0)) { $0 + $1.bytes })
        return AdvisorDiagnosisResult(
            query: query,
            providerLabel: providerLabel,
            reclaimableBytes: reclaimable,
            totalAttributedBytes: totalAttributed,
            summary: envelope.summary,
            slices: Array(slices.prefix(3)),
            proposals: validated,
            redactedPayloadJSON: redactedPayloadJSON
        )
    }

    private func validateProposal(
        _ item: LLMDiagnosisEnvelope.Item,
        knownByPath: [String: AdvisorContextPacket.FindingDigest],
        excludedPaths: [String],
        normalizedHome: String
    ) -> AdvisorProposal {
        let rawKind = AdvisorActionKind(rawValue: item.actionKind) ?? .manualGuidance
        let matchedFinding = knownByPath[item.title]
        let isExcluded = excludedPaths.contains {
            item.title == $0 || item.title.hasPrefix($0 + "/")
        }

        let effectiveKind: AdvisorActionKind
        let isProtected: Bool
        let guardStatus: String
        if rawKind == .trashPath {
            if let matched = matchedFinding, !isExcluded, matched.risk.lowercased() == "safe" {
                effectiveKind = .trashPath
                isProtected = false
                guardStatus = "白名单通过"
            } else if isExcluded {
                effectiveKind = .addExclusion
                isProtected = true
                guardStatus = "命中全局排除列表"
            } else {
                effectiveKind = .manualGuidance
                isProtected = true
                guardStatus = "未在安全白名单内，已降级为只读建议"
            }
        } else {
            effectiveKind = rawKind
            isProtected = true
            guardStatus = rawKind == .addExclusion ? "建议保护目录" : "非删除类指引"
        }

        let resolvedBytes = matchedFinding?.bytes ?? item.sizeBytes ?? 0
        let expandedPath: String? =
            if item.title.hasPrefix("~/") {
                normalizedHome + String(item.title.dropFirst())
            } else if item.title.hasPrefix(normalizedHome + "/") {
                item.title
            } else {
                nil
            }

        return AdvisorProposal(
            id: matchedFinding?.id ?? UUID().uuidString.lowercased(),
            title: item.title,
            path: expandedPath,
            sizeBytes: resolvedBytes,
            actionKind: effectiveKind,
            riskLabel: item.riskLabel ?? (isProtected ? "建议" : "安全"),
            isCaution: item.isCaution ?? false,
            isProtected: isProtected,
            isSelectedByDefault: effectiveKind == .trashPath && !isProtected,
            lastAccessedText: matchedFinding == nil ? "AI 分析" : "基于最近扫描",
            sourceText: item.sourceText ?? matchedFinding?.targetName ?? "智能顾问",
            guardStatusText: guardStatus,
            rationale: item.rationale
        )
    }

    private static func extractJSONObject(from text: String) -> String {
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}") else {
            return text
        }
        return String(text[start...end])
    }
}

private struct LLMDiagnosisEnvelope: Decodable {
    struct Item: Decodable {
        let title: String
        let actionKind: String
        let sizeBytes: UInt64?
        let isCaution: Bool?
        let riskLabel: String?
        let sourceText: String?
        let rationale: String

        enum CodingKeys: String, CodingKey {
            case title
            case actionKind = "action_kind"
            case sizeBytes = "size_bytes"
            case isCaution = "is_caution"
            case riskLabel = "risk_label"
            case sourceText = "source_text"
            case rationale
        }
    }

    let summary: String
    let proposals: [Item]
}
