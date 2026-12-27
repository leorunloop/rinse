import Foundation
import RinseContract

/// 清理页智能顾问解析器：组装提示词、容错解析结构化 JSON 并用本地白名单合成策略勾选方案。
enum ScanFindingsAnalyzer {
    static let systemPrompt = """
        你是 macOS 清理工具 Rinse 的智能顾问。请根据输入的脱敏扫描候选 JSON，帮用户快速看清每项缓存删掉后的真实影响，并分层归类。
        规则：
        1. 严禁编造不存在的 ID，只针对输入 items 中出现的 findingID 输出。
        2. 每条 subtitle 用简洁中文写清「是什么 · 删后影响」，控制在 20 字以内，例如：
           - 「Chrome 网页缓存 · 删后短期重下」
           - 「今日活跃前端依赖仓库 · 建议保留」
           - 「客户端更新包残留 · 零副作用可清」
           - 「旧版迁移临时缓存 · 删后不重建」
        3. tier 只能取以下三值之一：
           - "zero_side_effect"：更新包残留（*-updater）、旧迁移缓存、过期日志等，删后零副作用、不会立刻重建。
           - "rebuildable_cache"：浏览器缓存、普通应用缓存，删后短期内会随使用重建。
           - "keep_active"：近期（尤其 0-3 天内）活跃的包管理器仓库（pnpm/npm/Homebrew/Cargo/Go 等）或刚动过的开发缓存，建议保留以免重下。
        4. summary 用一句不超过 28 字的简洁中文概括本次最大占比来源与清理建议，不要套话，确保单行展示不换行。
           必须严格依据输入中真实出现的 displayPath 和 category 概括（例如 Caches/Google 写「Google 缓存」，严禁误写成 Go 或编造未出现的构建产物）；若存在显著的 deltaBytes 暴涨项，可优先点出。
        5. 只返回一个紧凑合法的 JSON 对象（不要 markdown 代码块与额外说明），格式如下：
        {"summary":"28字以内单行核心结论","items":[{"finding_id":"原样引用输入中的 findingID","subtitle":"20字以内人话说明","tier":"zero_side_effect"}]}
        """

    /// 解析模型返回的 JSON，兼容常见字段变体，校验 ID 白名单并基于分级确定性合成策略勾选方案。
    static func parse(
        rawText: String,
        packet: ScanAdvisorPacket
    ) throws -> ScanAdvisorResult {
        let jsonText = extractJSONObject(from: rawText)
        guard let envelope = decodeEnvelope(from: jsonText) else {
            throw RemoteAdvisorGateway.GatewayError.invalidResponse("模型未返回有效的清理分析 JSON。")
        }

        let itemByID = Dictionary(
            packet.items.map { ($0.findingID, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        var adviceByID: [String: ScanFindingAdvice] = [:]
        for raw in envelope.items {
            guard itemByID[raw.findingID] != nil else { continue }
            let subtitle = raw.subtitle.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !subtitle.isEmpty else { continue }
            let tier = parseTier(raw.tier)
            adviceByID[raw.findingID] = ScanFindingAdvice(
                findingID: raw.findingID,
                subtitle: subtitle,
                tier: tier
            )
        }

        let summary = envelope.summary.trimmingCharacters(in: .whitespacesAndNewlines)
        return ScanAdvisorResult(
            summary: summary.isEmpty ? "已完成本次清理清单的影响评估，可按下方方案一键勾选。" : summary,
            adviceByFindingID: adviceByID
        )
    }

    private static func parseTier(_ raw: String?) -> ScanAdviceTier {
        guard let normalized = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else {
            return .rebuildableCache
        }
        if let exact = ScanAdviceTier(rawValue: normalized) {
            return exact
        }
        if normalized.contains("zero") || normalized.contains("safe") {
            return .zeroSideEffect
        }
        if normalized.contains("keep") || normalized.contains("active") {
            return .keepActive
        }
        return .rebuildableCache
    }

    private static func extractJSONObject(from text: String) -> String {
        let stripped = stripMarkdownFence(text)
        guard let start = stripped.firstIndex(of: "{") else { return stripped }
        if let end = stripped.lastIndex(of: "}"), end >= start {
            return String(stripped[start...end])
        }
        return String(stripped[start...])
    }

    private static func stripMarkdownFence(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("```") else { return trimmed }
        var lines = trimmed.components(separatedBy: .newlines)
        if !lines.isEmpty { lines.removeFirst() }
        if let last = lines.last, last.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
            lines.removeLast()
        }
        return lines.joined(separator: "\n")
    }

    /// 容错解码：先按完整 JSON 解析；若被 max_tokens 截断，则自动补全末尾闭合括号再救回已生成的条目。
    private static func decodeEnvelope(from jsonText: String) -> LLMScanAdviceEnvelope? {
        if let decoded = decodeFlexibleObject(jsonText) {
            return decoded
        }
        // 截断修复：退回到最后一个完整的 `}`，补齐 `]}` 后重试。
        if let lastBrace = jsonText.lastIndex(of: "}") {
            let candidate = String(jsonText[...lastBrace]) + "]}"
            if let decoded = decodeFlexibleObject(candidate) {
                return decoded
            }
        }
        return nil
    }

    private static func decodeFlexibleObject(_ jsonText: String) -> LLMScanAdviceEnvelope? {
        guard let data = jsonText.data(using: .utf8),
            let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            return nil
        }
        let summary = (root["summary"] as? String) ?? ""
        let rawArray =
            (root["items"] as? [[String: Any]])
            ?? (root["verdicts"] as? [[String: Any]])
            ?? (root["results"] as? [[String: Any]])
            ?? []
        guard !rawArray.isEmpty || !summary.isEmpty else { return nil }

        let items = rawArray.compactMap { dict -> LLMScanAdviceEnvelope.Item? in
            guard
                let id = (dict["finding_id"] as? String)
                    ?? (dict["findingID"] as? String)
                    ?? (dict["id"] as? String)
            else {
                return nil
            }
            let subtitle =
                (dict["subtitle"] as? String)
                ?? (dict["reason"] as? String)
                ?? (dict["impact"] as? String)
                ?? ""
            let tier = dict["tier"] as? String
            return LLMScanAdviceEnvelope.Item(findingID: id, subtitle: subtitle, tier: tier)
        }
        return LLMScanAdviceEnvelope(summary: summary, items: items)
    }
    static let singleItemSystemPrompt = """
        你是 macOS 清理工具 Rinse 的智能顾问。请根据输入的单条候选目录脱敏元数据（含直接子项名称与扩展名分布），判断它到底是什么缓存以及删除后的真实影响。
        规则：
        1. 必须依据 displayPath 和 childSamples 中的真实子目录/文件名判断（例如 Caches/Google 下含 Chrome 或 GoogleSoftwareUpdate 就明确写 Chrome/Google 缓存，严禁臆测）。
        2. subtitle 控制在 20 字以内，格式为「是什么 · 删后影响」，供列表行内副标题展示。
        3. detail 用 1-2 句简洁中文（不超过 70 字）结合抽样到的子项说明删后是否会重建、是否影响登录态或开发构建速度。
        4. tier 只能取 "zero_side_effect"、"rebuildable_cache" 或 "keep_active"。
        5. 只返回一个紧凑合法的 JSON 对象（不要 markdown 代码块与额外说明）：
        {"subtitle":"20字以内","detail":"70字以内具体说明","tier":"rebuildable_cache"}
        """

    /// 解析单条深度诊断 JSON。
    static func parseSingle(
        rawText: String,
        findingID: String
    ) throws -> ScanFindingAdvice {
        let jsonText = extractJSONObject(from: rawText)
        guard let data = jsonText.data(using: .utf8),
            let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            throw RemoteAdvisorGateway.GatewayError.invalidResponse("模型未返回有效的单条诊断 JSON。")
        }
        let subtitle =
            ((root["subtitle"] as? String)
            ?? (root["reason"] as? String)
                ?? (root["impact"] as? String)
                    ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !subtitle.isEmpty else {
            throw RemoteAdvisorGateway.GatewayError.invalidResponse("模型单条诊断缺少核心结论。")
        }
        let detail =
            ((root["detail"] as? String)
            ?? (root["explanation"] as? String)
                ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return ScanFindingAdvice(
            findingID: findingID,
            subtitle: subtitle,
            tier: parseTier(root["tier"] as? String),
            detail: detail.isEmpty ? nil : detail
        )
    }
}

private struct LLMScanAdviceEnvelope {
    struct Item {
        let findingID: String
        let subtitle: String
        let tier: String?
    }

    let summary: String
    let items: [Item]
}

extension RemoteAdvisorGateway {
    package func analyzeScanFindings(
        packet: ScanAdvisorPacket,
        provider: AIProviderConfig?,
        apiKey: String?
    ) async throws -> ScanAdvisorResult {
        guard let provider else {
            throw GatewayError.missingProvider
        }
        let userPrompt = "请分析以下脱敏清理候选 JSON 并给出摘要与逐项影响说明：\n\(packet.compactJSON())"
        let rawText = try await sendCompletion(
            systemPrompt: ScanFindingsAnalyzer.systemPrompt,
            userPrompt: userPrompt,
            provider: provider,
            apiKey: apiKey,
            maxTokens: 4_096
        )
        return try ScanFindingsAnalyzer.parse(rawText: rawText, packet: packet)
    }

    package func analyzeSingleScanFinding(
        packet: ScanSingleFindingPacket,
        provider: AIProviderConfig?,
        apiKey: String?
    ) async throws -> ScanFindingAdvice {
        guard let provider else {
            throw GatewayError.missingProvider
        }
        let userPrompt = "请结合以下单条缓存目录的脱敏元数据抽样进行深度诊断：\n\(packet.compactJSON())"
        let rawText = try await sendCompletion(
            systemPrompt: ScanFindingsAnalyzer.singleItemSystemPrompt,
            userPrompt: userPrompt,
            provider: provider,
            apiKey: apiKey,
            maxTokens: 512
        )
        return try ScanFindingsAnalyzer.parseSingle(rawText: rawText, findingID: packet.findingID)
    }
}
