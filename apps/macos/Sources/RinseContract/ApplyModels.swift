import Foundation

// ABI 3 的清理与撤销契约（`rinse_apply_json` / `rinse_rollback_json`）。
//
// 与 `Plan.swift` 同一个约定：字段含义以 Rust 侧 `rinse-core::apply` 为准，
// 键名由 ContractCodec 统一从 snake_case 转成驼峰。这里只声明界面用得到的部分。

/// 一条待执行的清理项。
///
/// `category` 不发给内核（它只看路径与风险）：这是界面用来分组展示说明的本地字段，
/// 因此不参与编码。
package struct ApplyItem: Encodable, Equatable, Sendable {
    /// 对应 ``Finding/id``。
    package let findingID: String
    /// 绝对路径。
    package let path: String
    /// 计划里的字节数。
    package let bytes: UInt64
    /// 扫描时判定的风险等级。
    package let risk: Risk
    /// 采取的动作。当前只有移入废纸篓。
    package let action: CleanAction
    /// 界面上这一项属于哪个扫描域（`ScanDomain.id`）；只用于分组展示说明，不发给内核。
    package let categoryID: String

    private enum CodingKeys: String, CodingKey {
        case findingID = "findingId"
        case path, bytes, risk, action
    }

    /// `Risk` 只实现了宽松解码（要容忍内核将来新增的取值），发请求时按原始值写出。
    package func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(findingID, forKey: .findingID)
        try container.encode(path, forKey: .path)
        try container.encode(bytes, forKey: .bytes)
        try container.encode(risk.rawValue, forKey: .risk)
        try container.encode(action, forKey: .action)
    }

    package init(
        findingID: String,
        path: String,
        bytes: UInt64,
        risk: Risk,
        categoryID: String = "other"
    ) {
        self.findingID = findingID
        self.path = path
        self.bytes = bytes
        self.risk = risk
        self.action = .moveToTrash
        self.categoryID = categoryID
    }
}

/// 清理动作。只有一种，保留枚举是为了契约可扩展。
package enum CleanAction: String, Encodable, Sendable {
    /// 移入系统废纸篓（可恢复）。唯一被实现的动作。
    case moveToTrash = "move_to_trash"
}

/// `apply` 的请求体。
package struct ApplyRequest: Encodable, Equatable, Sendable {
    /// 允许域根：所有路径都必须严格位于它之内。
    package let home: String
    /// 给人看的范围名（如「全部」「包管理器缓存」）。
    package let scopeLabel: String
    /// 是否允许执行谨慎项。`false` 时内核一律跳过 `Caution`。
    package let allowCaution: Bool
    /// 待执行项。
    package let items: [ApplyItem]

    package init(home: String, scopeLabel: String, allowCaution: Bool, items: [ApplyItem]) {
        self.home = home
        self.scopeLabel = scopeLabel
        self.allowCaution = allowCaution
        self.items = items
    }
}

/// 单条清理结果的状态。
package enum ApplyStatus: String, Codable, Sendable {
    /// 已移入废纸篓。
    case trashed
    /// 因安全校验未通过或已被移出而跳过。
    case skipped
    /// 系统调用失败（权限、占用、IO）。
    case failed
}

/// 跳过原因的结构化分类。
///
/// 界面按它聚合「为什么没清掉」，不再解析 ``ApplyOutcome/reason`` 的中文文案：
/// 文案可以随时改，分类不受影响。内核新增取值时落回 ``unknown``，不会让整份载荷解码失败。
package enum ApplySkipCode: String, LenientDecodable, Encodable {
    /// 目标正被进程打开或写入。
    case inUse = "in_use"
    /// 目标在扫描后已经不存在。
    case missing
    /// 目标已变成符号链接；内核拒绝跟随。
    case symlink
    /// 目标位于其他卷（可能是外接盘）。
    case crossDevice = "cross_device"
    /// 目标越出允许域。
    case outOfScope = "out_of_scope"
    /// 风险等级不允许清理。
    case riskDenied = "risk_denied"
    /// 与批次内已有条目重复，或位于已移出的父目录之下。
    case duplicateOrNested = "duplicate_or_nested"
    /// 占用探测失败；查不清就不动。
    case probeFailed = "probe_failed"
    /// 本 App 不认识的取值。
    case unknown
}

/// 单条清理结果。
package struct ApplyOutcome: Decodable, Encodable, Equatable, Identifiable, Sendable {
    /// 对应请求里那条的 ``Finding/id``。
    package let findingID: String
    /// 原路径。
    package let path: String
    /// 本条结果。
    package let status: ApplyStatus
    /// 计划字节数。
    package let bytes: UInt64
    /// 实际落点（仅 `trashed` 时有值）。
    package let trashedPath: String?
    /// 跳过或失败的原因。
    package let reason: String?
    /// 跳过原因的结构化分类；成功、系统失败或旧版内核未提供时为 `nil`。
    package let skipCode: ApplySkipCode?
    /// 占用目标、导致跳过的进程名；仅 ``ApplySkipCode/inUse`` 时可能非空。
    package let blockingProcesses: [String]

    /// 列表用的身份：与请求一一对应。
    package var id: String { findingID }

    private enum CodingKeys: String, CodingKey {
        case findingID = "findingId"
        case path, status, bytes, trashedPath, reason, skipCode, blockingProcesses
    }

    /// 新字段都是可选的：旧内核的 JSON 缺 `skip_code` / `blocking_processes` 也能解码。
    package init(
        findingID: String,
        path: String,
        status: ApplyStatus,
        bytes: UInt64,
        trashedPath: String?,
        reason: String?,
        skipCode: ApplySkipCode? = nil,
        blockingProcesses: [String] = []
    ) {
        self.findingID = findingID
        self.path = path
        self.status = status
        self.bytes = bytes
        self.trashedPath = trashedPath
        self.reason = reason
        self.skipCode = skipCode
        self.blockingProcesses = blockingProcesses
    }

    package init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        findingID = try container.decode(String.self, forKey: .findingID)
        path = try container.decode(String.self, forKey: .path)
        status = try container.decode(ApplyStatus.self, forKey: .status)
        bytes = try container.decode(UInt64.self, forKey: .bytes)
        trashedPath = try container.decodeIfPresent(String.self, forKey: .trashedPath)
        reason = try container.decodeIfPresent(String.self, forKey: .reason)
        skipCode = try container.decodeIfPresent(ApplySkipCode.self, forKey: .skipCode)
        blockingProcesses = try container.decodeIfPresent([String].self, forKey: .blockingProcesses) ?? []
    }
}

/// `apply` 的结果。
package struct ApplyReport: Decodable, Encodable, Equatable, Sendable {
    /// 本批次 id，撤销时用它。
    package let batchID: String
    /// 内核写的 journal 文件路径。
    package let journalPath: String
    /// 完成时间（Unix 秒）。
    package let completedAtUnix: UInt64
    /// 成功移出的条数。
    package let trashedCount: UInt64
    /// 成功移出的字节合计（按计划值，不是重新 stat 的结果）。
    package let trashedBytes: UInt64
    /// 跳过条数（扫描后被动过、被占用、越界等）。
    package let skippedCount: UInt64
    /// 系统调用失败条数。
    package let failedCount: UInt64
    /// 逐条结果，顺序与请求一致。
    package let outcomes: [ApplyOutcome]

    private enum CodingKeys: String, CodingKey {
        case batchID = "batchId"
        case journalPath, completedAtUnix, trashedCount, trashedBytes, skippedCount, failedCount,
            outcomes
    }

    /// 是否有可撤销的内容。
    package var canRollback: Bool { trashedCount > 0 }

    /// 成功移出的条目。
    package var trashedOutcomes: [ApplyOutcome] {
        outcomes.filter { $0.status == .trashed }
    }

    /// 跳过与失败的条目，供结果条展开查看。
    package var problemOutcomes: [ApplyOutcome] {
        outcomes.filter { $0.status != .trashed }
    }
}

/// `rollback` 的请求体。
package struct RollbackRequest: Encodable, Equatable, Sendable {
    /// 允许域根。
    package let home: String
    /// 要撤销的批次 id。
    package let batchID: String

    private enum CodingKeys: String, CodingKey {
        case home
        case batchID = "batchId"
    }

    package init(home: String, batchID: String) {
        self.home = home
        self.batchID = batchID
    }
}

/// 单条回滚结果的状态。
package enum RollbackStatus: String, Decodable, Sendable {
    /// 已放回原路径。
    case restored
    /// 安全跳过（原路径已被重建、废纸篓里已不存在等）。
    case skipped
    /// 系统调用失败。
    case failed
}

/// 单条回滚结果。
package struct RollbackOutcome: Decodable, Equatable, Identifiable, Sendable {
    /// 对应批次里的 ``Finding/id``。
    package let findingID: String
    /// 原路径。
    package let path: String
    /// 从哪个废纸篓路径放回。
    package let trashedPath: String
    /// 本条结果。
    package let status: RollbackStatus
    /// 跳过或失败的原因；成功放回时为 `nil`。
    package let reason: String?

    /// 列表用的身份：与批次条目一一对应。
    package var id: String { findingID }

    private enum CodingKeys: String, CodingKey {
        case findingID = "findingId"
        case path, trashedPath, status, reason
    }
}

/// `rollback` 的结果。
package struct RollbackReport: Decodable, Equatable, Sendable {
    /// 被撤销的批次 id。
    package let batchID: String
    /// 完成时间（Unix 秒）。
    package let completedAtUnix: UInt64
    /// 成功放回的条数。
    package let restoredCount: UInt64
    /// 安全跳过的条数（原路径已被重建等）。
    package let skippedCount: UInt64
    /// 系统调用失败条数。
    package let failedCount: UInt64
    /// 逐条结果，顺序为逆序（与执行顺序相反）。
    package let outcomes: [RollbackOutcome]

    private enum CodingKeys: String, CodingKey {
        case batchID = "batchId"
        case completedAtUnix, restoredCount, skippedCount, failedCount, outcomes
    }

    /// 成功放回的条目 id：用来把它们从「已清理」集合里移除。
    package var restoredIDs: Set<String> {
        Set(outcomes.filter { $0.status == .restored }.map(\.findingID))
    }

    /// 未能恢复的条目。
    package var problemOutcomes: [RollbackOutcome] {
        outcomes.filter { $0.status != .restored }
    }
}
