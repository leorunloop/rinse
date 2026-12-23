import Foundation
import RinseContract

/// 重复文件按组 AI 判别引擎：Prompt 组装、JSON 解析、本地硬护栏与离线启发式降级。
enum SpaceDuplicateAnalyzer {
    static let systemPrompt = """
        你是 macOS 磁盘空间保守派顾问 Rinse。你的任务是分析内容完全相同的重复文件组，判断每一组的处置方式：
        - delete_all：组内全部副本都是更新器缓存或临时安装包（如 ~/Library/Caches/...），可直接清理。
        - keep_one：普通个人文件副本，需保留规范位置的一份（优先保留 Documents / Projects / Desktop 等目录，删除 Downloads / tmp / 临时目录中的多余副本），并指定 keep_entry_id。
        - keep_all：涉及工具链安装目录或内容寻址硬链接仓库（如 pnpm/store、mise、node_modules、.app 包、~/Library/Application Support/ 核心数据），删一份可能破坏环境，必须整组保留。
        - review：无法确定业务价值，交由用户人工确认。

        严格遵循：
        1. 宁可判 review 或 keep_all，绝不误判删除。
        2. 只返回输入 groups 中存在的 group_id 与对应组内的 entry_id。
        3. reason 控制在 36 字以内，直说「是什么 + 为什么这么判」。
        4. 只返回一个合法 JSON 对象（不要额外 markdown 说明）：
        {
          "groups": [
            {
              "group_id": "...",
              "verdict": "delete_all | keep_one | keep_all | review",
              "keep_entry_id": 123,
              "reason": "一句清晰的中文依据"
            }
          ]
        }
        """

    private static let storeMarkers = [
        "/pnpm/store/",
        "/.local/share/mise/",
        "/node_modules/",
        "/.cargo/",
        "/.rustup/",
        ".app/",
    ]

    /// 无远程模型时的确定性离线启发式判别。
    static func analyzeOffline(
        packet: SpaceDuplicateAnalysisPacket
    ) -> [SpaceDuplicateGroupVerdict] {
        packet.groups.map { group in
            let paths = group.entries.map(\.displayPath)
            if paths.contains(where: { path in storeMarkers.contains(where: path.contains) }) {
                return SpaceDuplicateGroupVerdict(
                    groupID: group.groupID,
                    verdict: .keepAll,
                    reason: "涉及工具链或包管理仓库，删除可能破坏本地环境。",
                    isOfflineHeuristic: true
                )
            }
            if !paths.isEmpty && paths.allSatisfy({ isCacheOrUpdater($0) }) {
                let deletable = deletableIDs(in: group, excludedPaths: packet.excludedPaths)
                if deletable.isEmpty {
                    return lockedKeepAll(groupID: group.groupID, offline: true)
                }
                return SpaceDuplicateGroupVerdict(
                    groupID: group.groupID,
                    verdict: .deleteAll,
                    recommendedDeleteEntryIDs: deletable,
                    reason: "均为应用缓存或更新器暂存包，删除后不影响主程序。",
                    isOfflineHeuristic: true
                )
            }
            let nonDownloads = group.entries.filter { !$0.displayPath.contains("/Downloads/") }
            let downloads = group.entries.filter { $0.displayPath.contains("/Downloads/") }
            if let keep = nonDownloads.first, !downloads.isEmpty {
                let deletable = deletableIDs(
                    in: group,
                    excluding: keep.entryID,
                    excludedPaths: packet.excludedPaths
                )
                return SpaceDuplicateGroupVerdict(
                    groupID: group.groupID,
                    verdict: .keepOne,
                    recommendedKeepEntryID: keep.entryID,
                    recommendedDeleteEntryIDs: deletable,
                    reason: "建议保留主目录副本，清理 Downloads 中的重复下载。",
                    isOfflineHeuristic: true
                )
            }
            return SpaceDuplicateGroupVerdict(
                groupID: group.groupID,
                verdict: .review,
                reason: "离线规则无法判断主副关系，请预览或配置模型确认。",
                isOfflineHeuristic: true
            )
        }
    }

    /// 解析模型 JSON 并对每个组应用本地硬护栏。
    static func parseAndGuard(
        rawText: String,
        packet: SpaceDuplicateAnalysisPacket
    ) throws -> [SpaceDuplicateGroupVerdict] {
        let jsonText = extractJSONObject(from: rawText)
        guard let data = jsonText.data(using: .utf8),
            let envelope = try? JSONDecoder().decode(LLMDuplicateEnvelope.self, from: data)
        else {
            throw RemoteAdvisorGateway.GatewayError.invalidResponse("模型未返回有效的重复组判别 JSON。")
        }

        let groupsByID = Dictionary(
            packet.groups.map { ($0.groupID, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        var resolved: [String: SpaceDuplicateGroupVerdict] = [:]
        for raw in envelope.groups {
            guard let group = groupsByID[raw.groupID] else { continue }
            resolved[raw.groupID] = guardGroup(
                raw: raw,
                group: group,
                excludedPaths: packet.excludedPaths
            )
        }
        return packet.groups.compactMap { resolved[$0.groupID] }
    }

    private static func guardGroup(
        raw: LLMDuplicateEnvelope.Item,
        group: SpaceDuplicateGroupInput,
        excludedPaths: [String]
    ) -> SpaceDuplicateGroupVerdict {
        let allDeletable = deletableIDs(in: group, excludedPaths: excludedPaths)
        if allDeletable.isEmpty {
            return lockedKeepAll(groupID: group.groupID, offline: false)
        }
        let kind = SpaceDuplicateVerdictKind(rawValue: raw.verdict.lowercased()) ?? .review
        let reasonText = raw.reason.trimmingCharacters(in: .whitespacesAndNewlines)
        let reason = reasonText.isEmpty ? "请结合文件路径确认后再决定。" : reasonText

        switch kind {
        case .deleteAll:
            let hasLocked = allDeletable.count < group.entries.count
            return SpaceDuplicateGroupVerdict(
                groupID: group.groupID,
                verdict: .deleteAll,
                recommendedDeleteEntryIDs: allDeletable,
                reason: reason,
                guardedByLocalRule: hasLocked,
                guardReason: hasLocked ? "部分副本受保护或已排除，已跳过" : nil
            )
        case .keepOne:
            let validKeepIDs = Set(group.entries.map(\.entryID))
            let keepID: UInt32? =
                if let candidate = raw.keepEntryID, validKeepIDs.contains(candidate) {
                    candidate
                } else {
                    group.entries.first { $0.isProtected || $0.isDataless }?.entryID
                        ?? group.entries.first { !$0.displayPath.contains("/Downloads/") }?.entryID
                        ?? group.entries.first?.entryID
                }
            let deletes =
                keepID.map {
                    deletableIDs(in: group, excluding: $0, excludedPaths: excludedPaths)
                } ?? []
            return SpaceDuplicateGroupVerdict(
                groupID: group.groupID,
                verdict: deletes.isEmpty ? .keepAll : .keepOne,
                recommendedKeepEntryID: keepID,
                recommendedDeleteEntryIDs: deletes,
                reason: reason
            )
        case .keepAll:
            return SpaceDuplicateGroupVerdict(
                groupID: group.groupID,
                verdict: .keepAll,
                reason: reason
            )
        case .review:
            return SpaceDuplicateGroupVerdict(
                groupID: group.groupID,
                verdict: .review,
                reason: reason
            )
        }
    }

    private static func deletableIDs(
        in group: SpaceDuplicateGroupInput,
        excluding keepID: UInt32? = nil,
        excludedPaths: [String]
    ) -> [UInt32] {
        group.entries.compactMap { entry in
            if let keepID, entry.entryID == keepID { return nil }
            if entry.isProtected || entry.isDataless { return nil }
            let excluded = excludedPaths.contains {
                !$0.isEmpty && (entry.displayPath == $0 || entry.displayPath.hasPrefix($0 + "/"))
            }
            return excluded ? nil : entry.entryID
        }
    }

    private static func lockedKeepAll(groupID: String, offline: Bool) -> SpaceDuplicateGroupVerdict {
        SpaceDuplicateGroupVerdict(
            groupID: groupID,
            verdict: .keepAll,
            reason: "组内副本受保护、已排除或仅存云端，已锁定保留。",
            guardedByLocalRule: true,
            guardReason: "本地护栏锁定",
            isOfflineHeuristic: offline
        )
    }

    private static func isCacheOrUpdater(_ path: String) -> Bool {
        let lower = path.lowercased()
        return lower.contains("/library/caches/")
            || lower.contains("/.cache/")
            || lower.contains("updater/pending")
            || lower.contains("-updater/pending")
    }

    private static func extractJSONObject(from text: String) -> String {
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}") else {
            return text
        }
        return String(text[start...end])
    }
}

private struct LLMDuplicateEnvelope: Decodable {
    struct Item: Decodable {
        let groupID: String
        let verdict: String
        let keepEntryID: UInt32?
        let reason: String

        enum CodingKeys: String, CodingKey {
            case groupID = "group_id"
            case verdict
            case keepEntryID = "keep_entry_id"
            case reason
        }
    }

    let groups: [Item]
}
