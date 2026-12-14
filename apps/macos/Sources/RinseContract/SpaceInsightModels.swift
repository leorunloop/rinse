import Foundation

// ABI 9 的 APFS 快照与空间诊断只读契约。字段名以 Rust 侧 JSON 为准。

/// 本地快照的归属类型。
package enum SpaceSnapshotKind: String, LenientDecodable, Codable, Sendable {
    /// Time Machine 本地快照。
    case timeMachine = "time_machine"
    /// 系统更新或启动快照。
    case systemUpdate = "system_update"
    /// 其他 APFS 本地快照。
    case other
    /// 本 App 不认识的未来快照类型。
    case unknown
}

/// 一个 APFS 本地快照的只读摘要。
package struct SpaceApfsSnapshot: Codable, Hashable, Sendable {
    /// 快照完整名称。
    package let name: String
    /// 快照 UUID。
    package let uuid: String
    /// APFS 事务 ID。
    package let xid: UInt64
    /// 从名称时间戳推导的 Unix 秒。
    package let createdUnix: UInt64?
    /// 是否可由系统自动清除。
    package let purgeable: Bool
    /// 快照归属类型。
    package let kind: SpaceSnapshotKind
    /// 归属类型的展示文案。
    package let kindLabel: String
    /// 仅供用户复制的只读参考命令。
    package let referenceCommand: String?
}

/// 当前卷的 APFS 本地快照报告。
package struct SpaceSnapshotReport: Codable, Hashable, Sendable {
    /// 查询的挂载点。
    package let mountPoint: String
    /// 当前卷是否支持 APFS 本地快照。
    package let apfsSupported: Bool
    /// 快照列表。
    package let snapshots: [SpaceApfsSnapshot]
    /// 降级或空结果的温和说明。
    package let note: String?
}

/// 启发式空间诊断的只读结果。
package struct SpaceInsightReport: Codable, Hashable, Sendable {
    /// 使用的策略标识。
    package let policy: String
    /// 一行诊断摘要。
    package let headline: String
    /// 口径与 APFS Clone 边界说明。
    package let notes: [String]
}
