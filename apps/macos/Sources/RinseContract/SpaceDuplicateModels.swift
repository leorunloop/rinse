import Foundation

/// 重复文件查重状态。
package enum SpaceDuplicateStatus: String, LenientDecodable, Codable, Equatable, Sendable {
    /// 尚未开始。
    case idle
    /// 正在查重。
    case scanning
    /// 已完成。
    case completed
    /// 已取消。
    case cancelled
    /// 失败。
    case failed
    /// 本 App 不认识的状态。
    case unknown
}

/// 三级漏斗当前阶段。
package enum SpaceDuplicateStage: String, LenientDecodable, Codable, Equatable, Sendable {
    /// 按体积筛选候选。
    case groupingBySize = "grouping_by_size"
    /// 快速头尾采样比对。
    case partialHashing = "partial_hashing"
    /// 全量内容校验。
    case fullHashing = "full_hashing"
    /// 已完成。
    case finished
    /// 本 App 不认识的阶段。
    case unknown
}

/// 查重进度。
package struct SpaceDuplicateProgress: Codable, Equatable, Sendable {
    /// 当前阶段。
    package let stage: SpaceDuplicateStage
    /// 通过体积门槛的候选文件数。
    package let candidatesCount: UInt64
    /// 当前阶段已处理文件数。
    package let hashedFiles: UInt64
    /// 当前阶段待处理文件总数。
    package let totalToHash: UInt64
    /// 累计读取并哈希的字节数。
    package let bytesHashed: UInt64
    /// 已确认的重复组数。
    package let groupsFound: UInt32
    /// 已耗时毫秒。
    package let elapsedMs: UInt64

    /// 创建进度。
    package init(
        stage: SpaceDuplicateStage,
        candidatesCount: UInt64,
        hashedFiles: UInt64,
        totalToHash: UInt64,
        bytesHashed: UInt64,
        groupsFound: UInt32,
        elapsedMs: UInt64
    ) {
        self.stage = stage
        self.candidatesCount = candidatesCount
        self.hashedFiles = hashedFiles
        self.totalToHash = totalToHash
        self.bytesHashed = bytesHashed
        self.groupsFound = groupsFound
        self.elapsedMs = elapsedMs
    }
}

/// 一组内容完全相同的文件。
package struct SpaceDuplicateGroup: Identifiable, Decodable, Equatable, Sendable {
    /// 组 ID；完整 BLAKE3 摘要。
    package let groupID: String
    /// 完整 BLAKE3 摘要。
    package let contentHash: String
    /// 单文件逻辑大小。
    package let logicalBytes: UInt64
    /// 保留一份后最多可释放的物理字节数。
    package let reclaimableBytes: UInt64
    /// 组内副本，按修改时间与路径排序。
    package let entries: [SpaceEntry]

    /// 稳定列表标识。
    package var id: String { groupID }

    private enum CodingKeys: String, CodingKey {
        case groupID = "groupId"
        case contentHash
        case logicalBytes
        case reclaimableBytes
        case entries
    }

    /// 创建重复组。
    package init(
        groupID: String,
        contentHash: String,
        logicalBytes: UInt64,
        reclaimableBytes: UInt64,
        entries: [SpaceEntry]
    ) {
        self.groupID = groupID
        self.contentHash = contentHash
        self.logicalBytes = logicalBytes
        self.reclaimableBytes = reclaimableBytes
        self.entries = entries
    }
}

/// 一页重复文件结果。
package struct SpaceDuplicatePage: Decodable, Equatable, Sendable {
    /// 本次查重使用的逻辑体积门槛。
    package let minBytes: UInt64
    /// 重复组数。
    package let totalGroups: UInt32
    /// 组内副本总数。
    package let totalDuplicateFiles: UInt32
    /// 全部组最多可释放的物理字节数。
    package let totalReclaimableBytes: UInt64
    /// 按可释放空间降序的重复组。
    package let groups: [SpaceDuplicateGroup]

    /// 创建重复文件页。
    package init(
        minBytes: UInt64,
        totalGroups: UInt32,
        totalDuplicateFiles: UInt32,
        totalReclaimableBytes: UInt64,
        groups: [SpaceDuplicateGroup]
    ) {
        self.minBytes = minBytes
        self.totalGroups = totalGroups
        self.totalDuplicateFiles = totalDuplicateFiles
        self.totalReclaimableBytes = totalReclaimableBytes
        self.groups = groups
    }
}

/// 查重快照。
package struct SpaceDuplicateSnapshot: Decodable, Equatable, Sendable {
    /// 会话 ID。
    package let sessionID: String
    /// 当前状态。
    package let status: SpaceDuplicateStatus
    /// 当前进度。
    package let progress: SpaceDuplicateProgress
    /// 完成后的页面。
    package let page: SpaceDuplicatePage?
    /// 失败原因。
    package let error: String?

    private enum CodingKeys: String, CodingKey {
        case sessionID = "sessionId"
        case status
        case progress
        case page
        case error
    }

    /// 创建查重快照。
    package init(
        sessionID: String,
        status: SpaceDuplicateStatus,
        progress: SpaceDuplicateProgress,
        page: SpaceDuplicatePage?,
        error: String?
    ) {
        self.sessionID = sessionID
        self.status = status
        self.progress = progress
        self.page = page
        self.error = error
    }
}

/// 启动重复文件查重的请求。
package struct SpaceDuplicateStartRequest: Encodable, Sendable {
    /// 会话 ID。
    package let sessionID: String
    /// 逻辑体积门槛。
    package let minBytes: UInt64

    private enum CodingKeys: String, CodingKey {
        case sessionID = "sessionId"
        case minBytes
    }

    /// 创建请求。
    package init(sessionID: String, minBytes: UInt64) {
        self.sessionID = sessionID
        self.minBytes = minBytes
    }
}
