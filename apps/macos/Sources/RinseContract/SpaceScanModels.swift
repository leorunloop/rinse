import Foundation

/// 快捷切片类型。
package enum SpaceSliceKind: String, LenientDecodable, Encodable, Sendable {
    /// 大文件。
    case largeFiles = "large_files"
    /// 久未变动文件。
    case staleFiles = "stale_files"
    /// 安装包与归档。
    case installersArchives = "installers_archives"
    /// 构建产物。
    case buildArtifacts = "build_artifacts"
    /// 媒体与工程文件。
    case mediaProjects = "media_projects"
    /// 模型与镜像文件。
    case modelImages = "model_images"
    /// 本 App 不认识的切片。
    case unknown
}

/// 列表排序方式。
package enum SpaceSortBy: String, LenientDecodable, Encodable, Sendable {
    /// 物理体积从大到小。
    case allocBytesDesc = "alloc_bytes_desc"
    /// 修改时间从旧到新。
    case modifiedAsc = "modified_asc"
    /// 名称升序。
    case nameAsc = "name_asc"
    /// 本 App 不认识的排序。
    case unknown
}

/// 切片查询参数。
package struct SpaceSliceQuery: Codable, Equatable, Sendable {
    /// 切片类型。
    package let kind: SpaceSliceKind
    /// 覆盖默认体积门槛。
    package let minAllocBytes: UInt64?
    /// 覆盖默认未变动天数。
    package let olderThanDays: UInt32?
    /// 排序方式。
    package let sort: SpaceSortBy
    /// 最大返回条数。
    package let limit: UInt32

    /// 创建切片查询。
    package init(
        kind: SpaceSliceKind,
        minAllocBytes: UInt64?,
        olderThanDays: UInt32?,
        sort: SpaceSortBy,
        limit: UInt32
    ) {
        self.kind = kind
        self.minAllocBytes = minAllocBytes
        self.olderThanDays = olderThanDays
        self.sort = sort
        self.limit = limit
    }
}

/// 切片查询结果。
package struct SpaceSlicePage: Decodable, Equatable, Sendable {
    /// 切片类型。
    package let kind: SpaceSliceKind
    /// 实际使用的体积门槛。
    package let minAllocBytes: UInt64
    /// 实际使用的未变动天数。
    package let olderThanDays: UInt32?
    /// 匹配项总数。
    package let totalCount: UInt32
    /// 匹配项物理字节总数。
    package let totalAllocBytes: UInt64
    /// 截断后的结果。
    package let entries: [SpaceEntry]

    /// 创建切片页。
    package init(
        kind: SpaceSliceKind,
        minAllocBytes: UInt64,
        olderThanDays: UInt32?,
        totalCount: UInt32,
        totalAllocBytes: UInt64,
        entries: [SpaceEntry]
    ) {
        self.kind = kind
        self.minAllocBytes = minAllocBytes
        self.olderThanDays = olderThanDays
        self.totalCount = totalCount
        self.totalAllocBytes = totalAllocBytes
        self.entries = entries
    }
}

/// 扫描状态。
package enum SpaceScanStatus: String, LenientDecodable, Sendable {
    /// 扫描中。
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

/// 扫描进度。
package struct SpaceScanProgress: Codable, Equatable, Sendable {
    /// 已扫目录数。
    package let dirsScanned: UInt64
    /// 已扫文件数。
    package let filesScanned: UInt64
    /// 已计入的物理字节数。
    package let bytesScanned: UInt64
    /// 当前正在扫描的路径。
    package let currentPath: String
    /// 已耗时毫秒。
    package let elapsedMs: UInt64
    /// 因权限跳过的目录数。
    package let inaccessibleDirCount: UInt64

    /// 创建进度。
    package init(
        dirsScanned: UInt64,
        filesScanned: UInt64,
        bytesScanned: UInt64,
        currentPath: String,
        elapsedMs: UInt64,
        inaccessibleDirCount: UInt64
    ) {
        self.dirsScanned = dirsScanned
        self.filesScanned = filesScanned
        self.bytesScanned = bytesScanned
        self.currentPath = currentPath
        self.elapsedMs = elapsedMs
        self.inaccessibleDirCount = inaccessibleDirCount
    }
}

/// 启动扫描的响应。
package struct SpaceScanStartResponse: Decodable, Equatable, Sendable {
    /// 会话 ID。
    package let sessionID: String
    /// 初始状态。
    package let status: SpaceScanStatus

    private enum CodingKeys: String, CodingKey {
        case sessionID = "sessionId"
        case status
    }

    /// 创建启动响应。
    package init(sessionID: String, status: SpaceScanStatus) {
        self.sessionID = sessionID
        self.status = status
    }
}

/// 轮询扫描的响应。
package struct SpaceScanSnapshot: Decodable, Equatable, Sendable {
    /// 会话 ID。
    package let sessionID: String
    /// 当前状态。
    package let status: SpaceScanStatus
    /// 当前进度。
    package let progress: SpaceScanProgress
    /// 完成后的卷摘要。
    package let volume: SpaceVolumeSummary?
    /// 完成后的根节点 ID。
    package let rootID: UInt32?
    /// 当前树节点数。
    package let totalNodes: UInt64
    /// 失败原因。
    package let error: String?

    private enum CodingKeys: String, CodingKey {
        case sessionID = "sessionId"
        case status
        case progress
        case volume
        case rootID = "rootId"
        case totalNodes
        case error
    }

    /// 创建快照。
    package init(
        sessionID: String,
        status: SpaceScanStatus,
        progress: SpaceScanProgress,
        volume: SpaceVolumeSummary?,
        rootID: UInt32?,
        totalNodes: UInt64,
        error: String?
    ) {
        self.sessionID = sessionID
        self.status = status
        self.progress = progress
        self.volume = volume
        self.rootID = rootID
        self.totalNodes = totalNodes
        self.error = error
    }
}

/// 释放会话的响应。
package struct SpaceSessionFreeResponse: Decodable, Equatable, Sendable {
    /// 是否释放了一个活跃会话。
    package let released: Bool

    /// 创建释放响应。
    package init(released: Bool) {
        self.released = released
    }
}

/// 启动空间扫描的请求。
package struct SpaceScanStartRequest: Encodable, Sendable {
    /// 扫描范围。
    package let scope: SpaceScanScope

    /// 创建请求。
    package init(scope: SpaceScanScope) {
        self.scope = scope
    }
}

/// 只带会话 ID 的请求。
package struct SpaceSessionRequest: Encodable, Sendable {
    /// 会话 ID。
    package let sessionID: String

    private enum CodingKeys: String, CodingKey {
        case sessionID = "sessionId"
    }

    /// 创建请求。
    package init(sessionID: String) {
        self.sessionID = sessionID
    }
}

/// 查询一层子节点的请求。
package struct SpaceChildrenRequest: Encodable, Sendable {
    /// 会话 ID。
    package let sessionID: String
    /// 当前节点 ID。
    package let nodeID: UInt32
    /// 排序方式。
    package let sort: SpaceSortBy
    /// 最大返回条数。
    package let limit: UInt32

    private enum CodingKeys: String, CodingKey {
        case sessionID = "sessionId"
        case nodeID = "nodeId"
        case sort
        case limit
    }

    /// 创建请求。
    package init(sessionID: String, nodeID: UInt32, sort: SpaceSortBy, limit: UInt32) {
        self.sessionID = sessionID
        self.nodeID = nodeID
        self.sort = sort
        self.limit = limit
    }
}

/// 查询快捷切片的请求。
package struct SpaceSliceRequest: Encodable, Sendable {
    /// 会话 ID。
    package let sessionID: String
    /// 切片类型。
    package let kind: SpaceSliceKind
    /// 覆盖默认体积门槛。
    package let minAllocBytes: UInt64?
    /// 覆盖默认未变动天数。
    package let olderThanDays: UInt32?
    /// 排序方式。
    package let sort: SpaceSortBy
    /// 最大返回条数。
    package let limit: UInt32

    private enum CodingKeys: String, CodingKey {
        case sessionID = "sessionId"
        case kind
        case minAllocBytes
        case olderThanDays
        case sort
        case limit
    }

    /// 创建请求。
    package init(sessionID: String, query: SpaceSliceQuery) {
        self.sessionID = sessionID
        kind = query.kind
        minAllocBytes = query.minAllocBytes
        olderThanDays = query.olderThanDays
        sort = query.sort
        limit = query.limit
    }
}
