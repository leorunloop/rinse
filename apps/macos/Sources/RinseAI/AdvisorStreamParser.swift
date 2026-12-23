import Foundation
import RinseContract

/// 统一解析三协议方言的 SSE 流式响应与常规 JSON 响应。
enum AdvisorStreamParser {
    /// 自动识别 `text/event-stream` 或普通 JSON 响应并提取完整文本内容。
    static func extractContent(
        from data: Data,
        response: URLResponse,
        dialect: AIProtocolDialect
    ) throws -> String {
        if isEventStream(response: response, data: data) {
            if let streamed = parseEventStream(data: data, dialect: dialect), !streamed.isEmpty {
                return streamed
            }
        }
        return try extractJSONContent(from: data, dialect: dialect)
    }

    private static func isEventStream(response: URLResponse, data: Data) -> Bool {
        if let http = response as? HTTPURLResponse,
            let contentType = http.value(forHTTPHeaderField: "Content-Type")?.lowercased(),
            contentType.contains("text/event-stream")
        {
            return true
        }
        guard
            let prefix = String(data: data.prefix(64), encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
        else {
            return false
        }
        return prefix.hasPrefix("data:") || prefix.hasPrefix("event:")
    }

    private static func parseEventStream(data: Data, dialect: AIProtocolDialect) -> String? {
        guard let raw = String(data: data, encoding: .utf8) else { return nil }
        var chunks: [String] = []
        var fallbackChunks: [String] = []

        for rawLine in raw.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard line.hasPrefix("data:") else { continue }
            let payload = String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)
            guard !payload.isEmpty, payload != "[DONE]",
                let jsonData = payload.data(using: .utf8),
                let object = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any]
            else {
                continue
            }

            if let piece = extractSSEDelta(from: object, dialect: dialect) {
                chunks.append(piece)
            } else if let reasoning = extractSSEReasoningFallback(from: object, dialect: dialect) {
                fallbackChunks.append(reasoning)
            }
        }

        if !chunks.isEmpty {
            return chunks.joined()
        }
        return fallbackChunks.isEmpty ? nil : fallbackChunks.joined()
    }

    private static func extractSSEDelta(
        from object: [String: Any],
        dialect: AIProtocolDialect
    ) -> String? {
        switch dialect {
        case .openAIChat:
            if let choices = object["choices"] as? [[String: Any]] {
                if let delta = choices.first?["delta"] as? [String: Any],
                    let text = delta["content"] as? String, !text.isEmpty
                {
                    return text
                }
                if let message = choices.first?["message"] as? [String: Any],
                    let text = message["content"] as? String, !text.isEmpty
                {
                    return text
                }
            }
        case .openAIResponses:
            let eventType = object["type"] as? String
            if eventType == "response.output_text.delta",
                let delta = object["delta"] as? String, !delta.isEmpty
            {
                return delta
            }
            if eventType == "response.output_text.done",
                let text = object["text"] as? String, !text.isEmpty
            {
                return text
            }
        case .anthropicMessages:
            if (object["type"] as? String) == "content_block_delta",
                let delta = object["delta"] as? [String: Any],
                (delta["type"] as? String) == "text_delta",
                let text = delta["text"] as? String, !text.isEmpty
            {
                return text
            }
        }
        return nil
    }

    private static func extractSSEReasoningFallback(
        from object: [String: Any],
        dialect: AIProtocolDialect
    ) -> String? {
        guard dialect == .openAIChat,
            let choices = object["choices"] as? [[String: Any]],
            let delta = choices.first?["delta"] as? [String: Any],
            let reasoning = delta["reasoning_content"] as? String,
            !reasoning.isEmpty
        else {
            return nil
        }
        return reasoning
    }

    private static func extractJSONContent(
        from data: Data,
        dialect: AIProtocolDialect
    ) throws -> String {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw RemoteAdvisorGateway.GatewayError.invalidResponse("响应不是有效 JSON 或 SSE 流。")
        }
        switch dialect {
        case .openAIChat:
            if let choices = root["choices"] as? [[String: Any]],
                let message = choices.first?["message"] as? [String: Any],
                let content = message["content"] as? String
            {
                return content
            }
        case .openAIResponses:
            if let text = root["output_text"] as? String {
                return text
            }
            if let output = root["output"] as? [[String: Any]],
                let firstContent = output.first?["content"] as? [[String: Any]],
                let text = firstContent.first?["text"] as? String
            {
                return text
            }
        case .anthropicMessages:
            if let content = root["content"] as? [[String: Any]],
                let text = content.first(where: { ($0["type"] as? String) == "text" })?["text"]
                    as? String
            {
                return text
            }
        }
        throw RemoteAdvisorGateway.GatewayError.invalidResponse("未在响应中找到文本字段。")
    }
}
