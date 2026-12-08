import Foundation

// ABI 4 的卸载执行契约：两段式执行、一次性提权动作、提权结果回写与回滚。

/// 一条待执行的卸载项。
package struct UninstallExecuteItem: Encodable, Equatable, Sendable {
    /// 扫描结果里的稳定条目 id。
    package let itemID: String
    /// 绝对路径。
    package let path: String
    /// 类别。
    package let category: UninstallCategory
    /// 字节数。
    package let bytes: UInt64
    /// 是否需要管理员权限。
    package let requiresAdmin: Bool
    /// 扫描置信度。
    package let confidence: MatchConfidence

    private enum CodingKeys: String, CodingKey {
        case itemID = "itemId"
        case path, category, bytes, requiresAdmin, confidence
    }

    /// 创建一条执行项。
    package init(
        itemID: String,
        path: String,
        category: UninstallCategory,
        bytes: UInt64,
        requiresAdmin: Bool,
        confidence: MatchConfidence
    ) {
        self.itemID = itemID
        self.path = path
        self.category = category
        self.bytes = bytes
        self.requiresAdmin = requiresAdmin
        self.confidence = confidence
    }

    /// 宽松解码枚举只实现了 `Decodable`；请求编码时显式写出原始值。
    package func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(itemID, forKey: .itemID)
        try container.encode(path, forKey: .path)
        try container.encode(category.rawValue, forKey: .category)
        try container.encode(bytes, forKey: .bytes)
        try container.encode(requiresAdmin, forKey: .requiresAdmin)
        try container.encode(confidence.rawValue, forKey: .confidence)
    }
}

/// 卸载执行请求。
package struct UninstallApplyRequest: Encodable, Equatable, Sendable {
    /// 允许域根。
    package let home: String
    /// 给人看的范围说明。
    package let scopeLabel: String
    /// 待执行项。
    package let items: [UninstallExecuteItem]
    /// 需要 forget 的 pkg 回执 id。
    package let pkgReceiptIDs: [String]

    private enum CodingKeys: String, CodingKey {
        case home, scopeLabel, items
        case pkgReceiptIDs = "pkgReceiptIds"
    }

    /// 创建请求。
    package init(
        home: String,
        scopeLabel: String,
        items: [UninstallExecuteItem],
        pkgReceiptIDs: [String] = []
    ) {
        self.home = home
        self.scopeLabel = scopeLabel
        self.items = items
        self.pkgReceiptIDs = pkgReceiptIDs
    }
}

/// Rust 审定后交给 Swift 一次性提权执行的白名单动作。
package enum PrivilegedAction: Decodable, Equatable, Sendable {
    /// 系统级 LaunchAgent / LaunchDaemon：bootout 后移入废纸篓。
    case bootoutAndTrashSystemPlist(itemID: String, path: String, bytes: UInt64)
    /// 系统域普通路径：移入废纸篓。
    case trashSystemPath(itemID: String, path: String, bytes: UInt64)
    /// 让 pkgutil 忘记安装回执。
    case forgetPkgReceipt(itemID: String, pkgID: String, plistPath: String)
    /// 本 App 不认识的动作；执行器会拒绝。
    case unknown

    private enum CodingKeys: String, CodingKey {
        case action
        case itemID = "itemId"
        case path, bytes
        case pkgID = "pkgId"
        case plistPath
    }

    /// 按 `action` 字段解码。
    package init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let action = try container.decode(String.self, forKey: .action)
        switch action {
        case "bootout_and_trash_system_plist":
            self = .bootoutAndTrashSystemPlist(
                itemID: try container.decode(String.self, forKey: .itemID),
                path: try container.decode(String.self, forKey: .path),
                bytes: try container.decode(UInt64.self, forKey: .bytes)
            )
        case "trash_system_path":
            self = .trashSystemPath(
                itemID: try container.decode(String.self, forKey: .itemID),
                path: try container.decode(String.self, forKey: .path),
                bytes: try container.decode(UInt64.self, forKey: .bytes)
            )
        case "forget_pkg_receipt":
            self = .forgetPkgReceipt(
                itemID: try container.decode(String.self, forKey: .itemID),
                pkgID: try container.decode(String.self, forKey: .pkgID),
                plistPath: try container.decode(String.self, forKey: .plistPath)
            )
        default:
            self = .unknown
        }
    }
}

/// 卸载执行报告。
package struct UninstallApplyReport: Decodable, Equatable, Sendable {
    /// 批次 id。
    package let batchID: String
    /// journal 路径。
    package let journalPath: String
    /// 完成时间（Unix 秒）。
    package let completedAtUnix: UInt64
    /// 已移入废纸篓条数。
    package let trashedCount: UInt64
    /// 已移入字节数。
    package let trashedBytes: UInt64
    /// 跳过条数。
    package let skippedCount: UInt64
    /// 失败条数。
    package let failedCount: UInt64
    /// 普通项逐条结果。
    package let outcomes: [ApplyOutcome]
    /// 待一次性提权执行的动作。
    package let pendingPrivileged: [PrivilegedAction]
    /// 用户级 LaunchAgent plist，桥接层应先 bootout。
    package let userLaunchAgentPlists: [String]
    /// 需要刷新 cfprefsd 的偏好 domain。
    package let preferenceDomains: [String]

    private enum CodingKeys: String, CodingKey {
        case batchID = "batchId"
        case journalPath, completedAtUnix, trashedCount, trashedBytes, skippedCount, failedCount,
            outcomes, pendingPrivileged, userLaunchAgentPlists, preferenceDomains
    }

    /// 是否还有待提权动作。
    package var hasPendingPrivileged: Bool { !pendingPrivileged.isEmpty }
}

/// Swift 回报的一条提权结果。
package struct PrivilegedOutcomeItem: Codable, Equatable, Sendable {
    /// 对应条目 id；ForgetPkgReceipt 用 pkg id。
    package let itemID: String
    /// 原路径。
    package let path: String
    /// 执行状态。
    package let status: ApplyStatus
    /// 实际废纸篓路径。
    package let trashedPath: String?
    /// 跳过或失败原因。
    package let reason: String?

    private enum CodingKeys: String, CodingKey {
        case itemID = "itemId"
        case path, status, trashedPath, reason
    }

    /// 创建结果。
    package init(
        itemID: String,
        path: String,
        status: ApplyStatus,
        trashedPath: String? = nil,
        reason: String? = nil
    ) {
        self.itemID = itemID
        self.path = path
        self.status = status
        self.trashedPath = trashedPath
        self.reason = reason
    }
}

/// 提权结果回写请求。
package struct RecordPrivilegedRequest: Encodable, Equatable, Sendable {
    /// 允许域根。
    package let home: String
    /// 批次 id。
    package let batchID: String
    /// 提权执行结果。
    package let outcomes: [PrivilegedOutcomeItem]

    private enum CodingKeys: String, CodingKey {
        case home
        case batchID = "batchId"
        case outcomes
    }

    /// 创建请求。
    package init(home: String, batchID: String, outcomes: [PrivilegedOutcomeItem]) {
        self.home = home
        self.batchID = batchID
        self.outcomes = outcomes
    }
}

/// 需要管理员权限放回的一条动作。
package struct PrivilegedRestoreAction: Decodable, Equatable, Sendable {
    /// 对应条目 id。
    package let itemID: String
    /// 当前废纸篓路径。
    package let trashedPath: String
    /// 原始路径。
    package let originalPath: String

    private enum CodingKeys: String, CodingKey {
        case itemID = "itemId"
        case trashedPath, originalPath
    }

    /// 创建放回动作。
    package init(itemID: String, trashedPath: String, originalPath: String) {
        self.itemID = itemID
        self.trashedPath = trashedPath
        self.originalPath = originalPath
    }
}

/// Swift 回报的一条系统域提权放回结果。
package struct PrivilegedRollbackOutcomeItem: Encodable, Equatable, Sendable {
    /// 对应条目 id。
    package let itemID: String
    /// 原路径。
    package let path: String
    /// 放回前的废纸篓路径。
    package let trashedPath: String
    /// 放回状态。
    package let status: RollbackStatus
    /// 跳过或失败原因。
    package let reason: String?

    private enum CodingKeys: String, CodingKey {
        case itemID = "itemId"
        case path, trashedPath, status, reason
    }

    /// 创建提权放回结果。
    package init(
        itemID: String,
        path: String,
        trashedPath: String,
        status: RollbackStatus,
        reason: String? = nil
    ) {
        self.itemID = itemID
        self.path = path
        self.trashedPath = trashedPath
        self.status = status
        self.reason = reason
    }

    /// `RollbackStatus` 仅实现 `Decodable`，编码时显式写出原始字符串。
    package func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(itemID, forKey: .itemID)
        try container.encode(path, forKey: .path)
        try container.encode(trashedPath, forKey: .trashedPath)
        try container.encode(status.rawValue, forKey: .status)
        try container.encodeIfPresent(reason, forKey: .reason)
    }
}

/// 系统域提权放回结果回写请求。
package struct RecordPrivilegedRollbackRequest: Encodable, Equatable, Sendable {
    /// 允许域根。
    package let home: String
    /// 批次 id。
    package let batchID: String
    /// 提权放回结果。
    package let outcomes: [PrivilegedRollbackOutcomeItem]

    private enum CodingKeys: String, CodingKey {
        case home
        case batchID = "batchId"
        case outcomes
    }

    /// 创建请求。
    package init(home: String, batchID: String, outcomes: [PrivilegedRollbackOutcomeItem]) {
        self.home = home
        self.batchID = batchID
        self.outcomes = outcomes
    }
}

/// 卸载回滚报告。
package struct UninstallRollbackReport: Decodable, Equatable, Sendable {
    /// 批次 id。
    package let batchID: String
    /// 完成时间（Unix 秒）。
    package let completedAtUnix: UInt64
    /// 已放回条数。
    package let restoredCount: UInt64
    /// 跳过条数。
    package let skippedCount: UInt64
    /// 失败条数。
    package let failedCount: UInt64
    /// 普通项回滚结果。
    package let outcomes: [RollbackOutcome]
    /// 待提权放回的系统域项。
    package let pendingPrivilegedRestore: [PrivilegedRestoreAction]
    /// 诚实提示。
    package let notes: [String]

    private enum CodingKeys: String, CodingKey {
        case batchID = "batchId"
        case completedAtUnix, restoredCount, skippedCount, failedCount, outcomes,
            pendingPrivilegedRestore, notes
    }
}

/// 单应用卸载扫描请求。
package struct UninstallScanRequest: Encodable, Equatable, Sendable {
    /// 允许域根。
    package let home: String
    /// 目标 `.app` 路径。
    package let appPath: String

    private enum CodingKeys: String, CodingKey {
        case home, appPath
    }

    /// 创建请求。
    package init(home: String, appPath: String) {
        self.home = home
        self.appPath = appPath
    }
}
