import Foundation

// ABI 6 的空间透视只读契约。字段名以 `crates/rinse-core/src/space/model.rs` 为准。

/// 空间树节点的形态。
package enum SpaceNodeKind: String, LenientDecodable, Sendable {
    /// 普通目录。
    case dir
    /// 普通文件。
    case file
    /// macOS 包，在树中作为叶级展示单元。
    case bundle
    /// 符号链接，不跟随也不计入内容体积。
    case symlink
    /// 本 App 不认识的形态。
    case unknown
}

/// 空间节点的语义标签位图。
package struct SpaceTagFlags: OptionSet, Codable, Hashable, Sendable {
    /// 原始位图。
    package let rawValue: UInt16

    /// 构建产物。
    package static let buildArtifact = SpaceTagFlags(rawValue: 1 << 0)
    /// 安装包与归档。
    package static let installerArchive = SpaceTagFlags(rawValue: 1 << 1)
    /// 媒体与工程文件。
    package static let mediaProject = SpaceTagFlags(rawValue: 1 << 2)
    /// 模型与镜像文件。
    package static let modelImage = SpaceTagFlags(rawValue: 1 << 3)
    /// 隐藏文件。
    package static let hidden = SpaceTagFlags(rawValue: 1 << 4)
    /// 云端占位。
    package static let dataless = SpaceTagFlags(rawValue: 1 << 5)
    /// 受保护路径。
    package static let protected = SpaceTagFlags(rawValue: 1 << 6)
    /// 硬链接的后续副本。
    package static let hardlinkDuplicate = SpaceTagFlags(rawValue: 1 << 7)

    /// 创建标签位图。
    package init(rawValue: UInt16) {
        self.rawValue = rawValue
    }

    /// 从数字位图解码。
    package init(from decoder: any Decoder) throws {
        rawValue = try decoder.singleValueContainer().decode(UInt16.self)
    }

    /// 编码为数字位图。
    package func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

/// 扫描范围。
package enum SpaceScanScope: Equatable, Codable, Sendable {
    /// 当前用户主目录。
    case home
    /// 整个数据卷。
    case fullDisk
    /// 用户指定的绝对目录。
    case customPath(String)

    private enum CodingKeys: String, CodingKey {
        case kind
        case path
    }

    private enum Kind: String, Codable {
        case home
        case fullDisk = "full_disk"
        case customPath = "custom_path"
    }

    /// 从 FFI 的标签对象解码。
    package init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Kind.self, forKey: .kind) {
        case .home:
            self = .home
        case .fullDisk:
            self = .fullDisk
        case .customPath:
            self = .customPath(try container.decode(String.self, forKey: .path))
        }
    }

    /// 编码为 FFI 的标签对象。
    package func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .home:
            try container.encode(Kind.home, forKey: .kind)
        case .fullDisk:
            try container.encode(Kind.fullDisk, forKey: .kind)
        case .customPath(let path):
            try container.encode(Kind.customPath, forKey: .kind)
            try container.encode(path, forKey: .path)
        }
    }
}

/// 卷容量对账摘要。
package struct SpaceVolumeSummary: Codable, Equatable, Sendable {
    /// 卷总容量。
    package let totalBytes: UInt64
    /// 本次扫描计入的物理字节数。
    package let scannedBytes: UInt64
    /// APFS 可清除空间。
    package let purgeableBytes: UInt64
    /// 不含可清除空间的真实可用字节数。
    package let availableBytes: UInt64
    /// 未扫描或受保护的空间。
    package let unscannedOrProtectedBytes: UInt64
    /// 因权限跳过的目录数。
    package let inaccessibleDirCount: UInt64

    /// 创建摘要。
    package init(
        totalBytes: UInt64,
        scannedBytes: UInt64,
        purgeableBytes: UInt64,
        availableBytes: UInt64,
        unscannedOrProtectedBytes: UInt64,
        inaccessibleDirCount: UInt64
    ) {
        self.totalBytes = totalBytes
        self.scannedBytes = scannedBytes
        self.purgeableBytes = purgeableBytes
        self.availableBytes = availableBytes
        self.unscannedOrProtectedBytes = unscannedOrProtectedBytes
        self.inaccessibleDirCount = inaccessibleDirCount
    }
}

/// 列表行的引导目标。
package enum SpaceGuideTarget: String, LenientDecodable, Sendable {
    /// 引导到清理页。
    case clean
    /// 引导到卸载页。
    case uninstall
    /// 本 App 不认识的引导目标。
    case unknown
}

/// 单层目录列表的一项。
package struct SpaceEntry: Identifiable, Decodable, Equatable, Sendable {
    /// 稳定节点 ID。
    package let id: UInt32
    /// 父节点 ID。
    package let parentID: UInt32
    /// 展示名。
    package let name: String
    /// 绝对路径。
    package let path: String
    /// 节点形态。
    package let kind: SpaceNodeKind
    /// 语义标签位图。
    package let tags: SpaceTagFlags
    /// 物理分配字节数。
    package let allocBytes: UInt64
    /// 逻辑字节数。
    package let logicalBytes: UInt64
    /// 子树内文件数。
    package let itemCount: UInt32
    /// 最新修改时间（Unix 秒）。
    package let modifiedUnix: UInt64
    /// 相对当前目录的占比。
    package let shareRatio: Double
    /// 是否受保护。
    package let protected: Bool
    /// 受保护原因。
    package let protectedReason: String?
    /// 可选引导目标。
    package let guide: SpaceGuideTarget?

    private enum CodingKeys: String, CodingKey {
        case id
        case parentID = "parentId"
        case name
        case path
        case kind
        case tags
        case allocBytes
        case logicalBytes
        case itemCount
        case modifiedUnix
        case shareRatio
        case protected
        case protectedReason
        case guide
    }

    /// 创建列表项。
    package init(
        id: UInt32,
        parentID: UInt32,
        name: String,
        path: String,
        kind: SpaceNodeKind,
        tags: SpaceTagFlags,
        allocBytes: UInt64,
        logicalBytes: UInt64,
        itemCount: UInt32,
        modifiedUnix: UInt64,
        shareRatio: Double,
        protected: Bool,
        protectedReason: String?,
        guide: SpaceGuideTarget?
    ) {
        self.id = id
        self.parentID = parentID
        self.name = name
        self.path = path
        self.kind = kind
        self.tags = tags
        self.allocBytes = allocBytes
        self.logicalBytes = logicalBytes
        self.itemCount = itemCount
        self.modifiedUnix = modifiedUnix
        self.shareRatio = shareRatio
        self.protected = protected
        self.protectedReason = protectedReason
        self.guide = guide
    }
}

/// 面包屑的一项。
package struct SpaceBreadcrumbItem: Identifiable, Codable, Equatable, Sendable {
    /// 节点 ID。
    package let id: UInt32
    /// 展示名。
    package let name: String
    /// 绝对路径。
    package let path: String

    /// 创建面包屑项。
    package init(id: UInt32, name: String, path: String) {
        self.id = id
        self.name = name
        self.path = path
    }
}

/// 当前目录的一层子节点。
package struct SpaceChildrenPage: Decodable, Equatable, Sendable {
    /// 当前节点 ID。
    package let nodeID: UInt32
    /// 从根到当前节点的面包屑。
    package let breadcrumbs: [SpaceBreadcrumbItem]
    /// 当前节点的聚合物理字节数。
    package let totalAllocBytes: UInt64
    /// 当前节点的子节点总数。
    package let totalCount: UInt32
    /// 排序并截断后的子节点。
    package let entries: [SpaceEntry]

    private enum CodingKeys: String, CodingKey {
        case nodeID = "nodeId"
        case breadcrumbs
        case totalAllocBytes
        case totalCount
        case entries
    }

    /// 创建目录页。
    package init(
        nodeID: UInt32,
        breadcrumbs: [SpaceBreadcrumbItem],
        totalAllocBytes: UInt64,
        totalCount: UInt32,
        entries: [SpaceEntry]
    ) {
        self.nodeID = nodeID
        self.breadcrumbs = breadcrumbs
        self.totalAllocBytes = totalAllocBytes
        self.totalCount = totalCount
        self.entries = entries
    }
}
