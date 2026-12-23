import Foundation
import RinseContract

/// 单页对话流中的消息模型（支持纯文本追问、带护栏建议卡的结论与行内错误恢复）。
package struct AdvisorChatMessage: Identifiable, Codable, Equatable, Sendable {
    package enum Role: String, Codable, Equatable, Sendable {
        case user
        case assistant
        case error
    }

    package let id: String
    package let role: Role
    package let text: String
    package let query: String
    package let result: AdvisorDiagnosisResult?

    package init(
        id: String = UUID().uuidString,
        role: Role,
        text: String,
        query: String = "",
        result: AdvisorDiagnosisResult? = nil
    ) {
        self.id = id
        self.role = role
        self.text = text
        self.query = query
        self.result = result
    }
}

/// 单条本地持久化的顾问会话记录。
package struct AdvisorConversationSession: Identifiable, Codable, Equatable, Sendable {
    package let id: String
    package var title: String
    package var updatedAt: Date
    package var messages: [AdvisorChatMessage]

    package init(
        id: String = UUID().uuidString.lowercased(),
        title: String,
        updatedAt: Date = Date(),
        messages: [AdvisorChatMessage]
    ) {
        self.id = id
        self.title = title
        self.updatedAt = updatedAt
        self.messages = messages
    }

    /// 该会话中所有顾问回复携带的建议总条数。
    package var proposalCount: Int {
        messages.reduce(0) { $0 + ($1.result?.proposals.count ?? 0) }
    }
}

/// 顾问会话历史存储协议（默认落盘本地 JSON，单测可注入内存实现）。
package protocol AdvisorHistoryStore: Sendable {
    func load() -> [AdvisorConversationSession]
    func save(_ sessions: [AdvisorConversationSession]) throws
}

/// 本地会话历史 JSON 存储：落在 `$HOME/Library/Application Support/Rinse/advisor-history.json`。
package struct FileAdvisorHistoryStore: AdvisorHistoryStore {
    package static let maxSessions = 30
    private let fileURL: URL

    package init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let support =
                FileManager.default.urls(
                    for: .applicationSupportDirectory,
                    in: .userDomainMask
                ).first ?? FileManager.default.homeDirectoryForCurrentUser
            self.fileURL =
                support
                .appendingPathComponent("Rinse", isDirectory: true)
                .appendingPathComponent("advisor-history.json", isDirectory: false)
        }
    }

    package func load() -> [AdvisorConversationSession] {
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let decoded = try? decoder.decode([AdvisorConversationSession].self, from: data) else {
            return []
        }
        return Array(decoded.sorted { $0.updatedAt > $1.updatedAt }.prefix(Self.maxSessions))
    }

    package func save(_ sessions: [AdvisorConversationSession]) throws {
        let trimmed = Array(sessions.sorted { $0.updatedAt > $1.updatedAt }.prefix(Self.maxSessions))
        let directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(trimmed)
        try data.write(to: fileURL, options: [.atomic])
    }
}
