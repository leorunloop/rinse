import Foundation

/// AI 对一组内容完全相同的重复文件的组级处置建议。
package enum SpaceDuplicateVerdictKind: String, Codable, Equatable, Sendable {
    /// 整组均为可安全清理的缓存或临时安装包（可整组清理）。
    case deleteAll = "delete_all"
    /// 保留规范位置的一份，其余副本建议删除。
    case keepOne = "keep_one"
    /// 涉及工具链、内容寻址仓库或受保护数据，建议整组保留。
    case keepAll = "keep_all"
    /// 需人工确认业务价值，不自动给出删除建议。
    case review
}

/// 喂给模型的单个重复文件组脱敏摘要。
package struct SpaceDuplicateGroupInput: Codable, Equatable, Sendable {
    /// 组内单个副本的脱敏元数据。
    package struct EntryDigest: Codable, Equatable, Sendable {
        /// 当前空间会话内的条目 ID。
        package let entryID: UInt32
        /// 脱敏后的完整路径（主目录前缀已替换为 `~`）。
        package let displayPath: String
        /// 距离最后一次修改的天数；未知时为 `nil`。
        package let modifiedDaysAgo: UInt64?
        /// 是否受系统或内核保护。
        package let isProtected: Bool
        /// 是否仅存于 iCloud 云端占位。
        package let isDataless: Bool

        package init(
            entryID: UInt32,
            displayPath: String,
            modifiedDaysAgo: UInt64?,
            isProtected: Bool,
            isDataless: Bool
        ) {
            self.entryID = entryID
            self.displayPath = displayPath
            self.modifiedDaysAgo = modifiedDaysAgo
            self.isProtected = isProtected
            self.isDataless = isDataless
        }
    }

    /// 重复组唯一标识（直接复用 `SpaceDuplicateGroup.id`）。
    package let groupID: String
    /// 单份文件的逻辑字节数。
    package let logicalBytes: UInt64
    /// 理论最多可释放字节数（总份数减一份）。
    package let reclaimableBytes: UInt64
    /// 组内各副本摘要（单组最多取前 12 份送审）。
    package let entries: [EntryDigest]

    package init(
        groupID: String,
        logicalBytes: UInt64,
        reclaimableBytes: UInt64,
        entries: [EntryDigest]
    ) {
        self.groupID = groupID
        self.logicalBytes = logicalBytes
        self.reclaimableBytes = reclaimableBytes
        self.entries = entries
    }
}

/// 喂给模型的批量重复组分析脱敏上下文包。
package struct SpaceDuplicateAnalysisPacket: Codable, Equatable, Sendable {
    /// 全局排除路径列表（已脱敏）。
    package let excludedPaths: [String]
    /// 待分析的重复文件组集合。
    package let groups: [SpaceDuplicateGroupInput]

    package init(excludedPaths: [String] = [], groups: [SpaceDuplicateGroupInput]) {
        self.excludedPaths = excludedPaths
        self.groups = groups
    }

    /// 序列化为紧凑 JSON 文本供模型消费。
    package func compactJSON() -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(self),
            let text = String(data: data, encoding: .utf8)
        else {
            return "{}"
        }
        return text
    }
}

/// 经过本地硬护栏校验后的单组重复文件裁决。
package struct SpaceDuplicateGroupVerdict: Identifiable, Codable, Equatable, Sendable {
    /// Identifiable 唯一标识，复用重复组 ID。
    package var id: String { groupID }
    /// 对应的重复组 ID。
    package let groupID: String
    /// 最终组级裁决（已过本地硬护栏校验）。
    package let verdict: SpaceDuplicateVerdictKind
    /// `keepOne` 模式下推荐保留的条目 ID。
    package let recommendedKeepEntryID: UInt32?
    /// 经本地护栏过滤后可安全推荐删除的条目 ID 列表。
    package let recommendedDeleteEntryIDs: [UInt32]
    /// 一句简洁的中文裁决依据。
    package let reason: String
    /// 是否由本地确定性硬护栏锁定。
    package let guardedByLocalRule: Bool
    /// 本地护栏说明（未触发时为 `nil`）。
    package let guardReason: String?
    /// 是否来自离线启发式规则。
    package let isOfflineHeuristic: Bool

    package init(
        groupID: String,
        verdict: SpaceDuplicateVerdictKind,
        recommendedKeepEntryID: UInt32? = nil,
        recommendedDeleteEntryIDs: [UInt32] = [],
        reason: String,
        guardedByLocalRule: Bool = false,
        guardReason: String? = nil,
        isOfflineHeuristic: Bool = false
    ) {
        self.groupID = groupID
        self.verdict = verdict
        self.recommendedKeepEntryID = recommendedKeepEntryID
        self.recommendedDeleteEntryIDs = recommendedDeleteEntryIDs
        self.reason = reason
        self.guardedByLocalRule = guardedByLocalRule
        self.guardReason = guardReason
        self.isOfflineHeuristic = isOfflineHeuristic
    }
}
