import Foundation

/// 进程分组的来源形态。
package enum ProcessGroupKind: String, Decodable, Equatable, Sendable {
    /// 来自一个 `.app` 包，主进程与 Helper / Renderer / XPC 已合并。
    case appBundle = "app_bundle"
    /// 不在 `.app` 内的用户进程（`node`、`gopls` 等）。
    case standaloneProcess = "standalone_process"
    /// 系统关键进程，只读展示，禁止勾选。
    case systemProtected = "system_protected"
}

/// 某个分组在观测窗口内的增长信号。
package struct MemoryGrowthSignal: Decodable, Equatable, Sendable {
    /// 观测跨度（分钟）。
    package let windowMinutes: UInt32
    /// 窗口内的净增长字节，可负。
    package let deltaBytes: Int64
    /// 是否达到「疑似泄漏」的判定阈值。
    package let isLeakingSuspected: Bool
}

/// 分组内一个子进程的明细。
package struct ProcessChildEntry: Decodable, Equatable, Sendable {
    /// 进程号。
    package let pid: Int32
    /// 进程名。
    package let name: String
    /// 物理内存足迹（字节）。
    package let footprintBytes: UInt64
    /// 是否属于可重置的大户子进程（阶段 2 不执行重置）。
    package let resettableSubprocess: Bool
}

/// 按 `.app` 或进程树聚合后的内存分组。
package struct MemoryProcessGroup: Identifiable, Decodable, Equatable, Sendable {
    /// 稳定 ID。
    package let id: String
    /// 来源形态。
    package let kind: ProcessGroupKind
    /// 展示名。
    package let name: String
    /// Bundle ID。
    package let bundleID: String?
    /// `.app` 路径。
    package let bundlePath: String?
    /// 主进程 PID。
    package let primaryPID: Int32
    /// 组内全部 PID。
    package let pids: [Int32]
    /// 组内进程数。
    package let processCount: Int
    /// 组内足迹合计（字节）。
    package let footprintBytes: UInt64
    /// 足迹是否来自 `ri_phys_footprint`。
    package let footprintExact: Bool
    /// 组内 CPU 占比（0–100）。
    package let cpuPercent: Double
    /// 组内是否有进程处于高磁盘 I/O 活跃。
    package let diskIoActive: Bool
    /// 是否受保护。
    package let protected: Bool
    /// 受保护原因。
    package let protectedReason: String?
    /// 增长信号。
    package let growth: MemoryGrowthSignal?
    /// 子进程明细。
    package let children: [ProcessChildEntry]

    private enum CodingKeys: String, CodingKey {
        case id
        case kind
        case name
        case bundleID = "bundleId"
        case bundlePath
        case primaryPID = "primaryPid"
        case pids
        case processCount
        case footprintBytes
        case footprintExact
        case cpuPercent
        case diskIoActive
        case protected
        case protectedReason
        case growth
        case children
    }
}

/// 规则层给出的释放建议。
package struct MemoryDrainAdvice: Decodable, Equatable, Sendable {
    /// 策略名，当前恒为 `heuristic`。
    package let policy: String
    /// 一句话诊断摘要。
    package let headline: String
    /// 建议释放的分组 ID。
    package let recommendedGroupIDs: [String]
    /// 诚实边界说明。
    package let notes: [String]

    private enum CodingKeys: String, CodingKey {
        case policy
        case headline
        case recommendedGroupIDs = "recommendedGroupIds"
        case notes
    }
}

/// 内存诊断快照报告。
package struct MemoryDrainSnapshotReport: Decodable, Equatable, Sendable {
    /// 数据格式版本。
    package let schemaVersion: Int
    /// 生成时间（Unix 秒）。
    package let generatedAtUnix: UInt64
    /// 内存与 swap 读数。
    package let memory: MemoryStat
    /// 全部分组。
    package let groups: [MemoryProcessGroup]
    /// 规则层建议。
    package let advice: MemoryDrainAdvice
}
