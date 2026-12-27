import Foundation
import RinseContract

/// 供单测与默认构造使用的无网络网关替身。
package struct NoopAdvisorGateway: AdvisorGateway {
    package init() {}

    package func testConnection(
        provider: AIProviderConfig,
        apiKey: String?
    ) async -> AIConnectionTestResult {
        AIConnectionTestResult(isSuccess: true, latencyMs: 1, message: "本地测试通过")
    }

    package func fetchModels(provider: AIProviderConfig, apiKey: String?) async throws -> [String] {
        provider.modelID.isEmpty ? [] : [provider.modelID]
    }

    package func diagnose(
        query: String,
        packet: AdvisorContextPacket,
        homePath: String,
        provider: AIProviderConfig?,
        apiKey: String?
    ) async throws -> AdvisorDiagnosisResult {
        AdvisorDiagnosisResult(
            query: query,
            providerLabel: provider?.displayName ?? "未配置模型",
            reclaimableBytes: 0,
            totalAttributedBytes: 0,
            summary: "已完成针对「\(query)」的本地检查。",
            slices: [],
            proposals: [],
            redactedPayloadJSON: packet.prettyPrintedJSON()
        )
    }

    package func analyzeSpace(
        packet: SpaceAnalysisPacket,
        provider: AIProviderConfig?,
        apiKey: String?
    ) async throws -> [SpaceEntryVerdict] {
        packet.items.map { item in
            SpaceEntryVerdict(
                entryID: item.entryID,
                verdict: item.isProtected ? .keep : .review,
                whatIsIt: item.kind == "dir" ? "目录" : "文件",
                impact: "请结合路径与内容确认后再决定。",
                canRebuild: false,
                guardedByLocalRule: item.isProtected,
                guardReason: item.isProtected ? "受系统保护" : nil,
                isOfflineHeuristic: true
            )
        }
    }

    package func analyzeDuplicates(
        packet: SpaceDuplicateAnalysisPacket,
        provider: AIProviderConfig?,
        apiKey: String?
    ) async throws -> [SpaceDuplicateGroupVerdict] {
        packet.groups.map { group in
            SpaceDuplicateGroupVerdict(
                groupID: group.groupID,
                verdict: .review,
                reason: "请结合路径确认。",
                isOfflineHeuristic: true
            )
        }
    }

    package func analyzeScanFindings(
        packet: ScanAdvisorPacket,
        provider: AIProviderConfig?,
        apiKey: String?
    ) async throws -> ScanAdvisorResult {
        ScanAdvisorResult(
            summary: "已完成本次清理清单的影响评估。",
            adviceByFindingID: [:]
        )
    }

    package func analyzeSingleScanFinding(
        packet: ScanSingleFindingPacket,
        provider: AIProviderConfig?,
        apiKey: String?
    ) async throws -> ScanFindingAdvice {
        ScanFindingAdvice(
            findingID: packet.findingID,
            subtitle: "\(packet.category) · 按需重建",
            tier: .rebuildableCache,
            detail: "根据目录抽样元数据评估，该项属于常规可重建缓存。"
        )
    }
}

/// 供单测使用的内存配置存储器。
package final class InMemoryAdvisorConfigStore: AdvisorConfigStore, @unchecked Sendable {
    private var stored: AdvisorConfig

    package init(initial: AdvisorConfig = .default) {
        stored = initial
    }

    package func load() -> AdvisorConfig { stored }
    package func save(_ config: AdvisorConfig) throws { stored = config }
}

/// 供单测使用的内存密钥存储器。
package final class InMemoryAdvisorCredentialStore: AdvisorCredentialStore, @unchecked Sendable {
    private var keys: [String: String] = [:]

    package init() {}

    package func loadKey(for providerID: String) -> String? { keys[providerID] }
    package func saveKey(_ key: String, for providerID: String) throws { keys[providerID] = key }
    package func deleteKey(for providerID: String) throws { keys.removeValue(forKey: providerID) }

    package func maskedKey(for providerID: String) -> String? {
        guard let raw = keys[providerID], !raw.isEmpty else { return nil }
        return raw.count > 8 ? "\(raw.prefix(4))••••\(raw.suffix(4))" : "••••"
    }
}

/// 供单测使用的内存历史存储器。
package final class InMemoryAdvisorHistoryStore: AdvisorHistoryStore, @unchecked Sendable {
    private var stored: [AdvisorConversationSession]

    package init(initial: [AdvisorConversationSession] = []) {
        stored = initial
    }

    package func load() -> [AdvisorConversationSession] { stored }
    package func save(_ sessions: [AdvisorConversationSession]) throws { stored = sessions }
}
