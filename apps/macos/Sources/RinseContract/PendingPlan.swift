import Foundation

/// 定时只读扫描产出的轻量摘要。
package struct PendingPlanSnapshot: Codable, Equatable, Sendable {
    /// schema 版本；当前为 1。
    package var schemaVersion: Int
    /// 扫描完成时的 Unix 时间戳。
    package var runAtUnix: UInt64
    /// 扫描使用的档位偏好。
    package var panel: DefaultPanelPreference
    /// 实际落地的具体面板名。
    package var resolvedPanel: String
    /// 可回收总字节数。
    package var reclaimableBytes: UInt64
    /// 可回收条目数。
    package var itemCount: Int
    /// Safe 可回收字节数。
    package var safeBytes: UInt64
    /// Caution 可回收字节数。
    package var cautionBytes: UInt64
    /// 扫描告警。
    package var warnings: [String]
    /// 用户是否已忽略。
    package var dismissed: Bool
    /// 上次扫描失败原因。
    package var lastError: String?

    package init(
        schemaVersion: Int = 1,
        runAtUnix: UInt64 = 0,
        panel: DefaultPanelPreference = .auto,
        resolvedPanel: String = "",
        reclaimableBytes: UInt64 = 0,
        itemCount: Int = 0,
        safeBytes: UInt64 = 0,
        cautionBytes: UInt64 = 0,
        warnings: [String] = [],
        dismissed: Bool = false,
        lastError: String? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.runAtUnix = runAtUnix
        self.panel = panel
        self.resolvedPanel = resolvedPanel
        self.reclaimableBytes = reclaimableBytes
        self.itemCount = itemCount
        self.safeBytes = safeBytes
        self.cautionBytes = cautionBytes
        self.warnings = warnings
        self.dismissed = dismissed
        self.lastError = lastError
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, runAtUnix, panel, resolvedPanel, reclaimableBytes, itemCount
        case safeBytes, cautionBytes, warnings, dismissed, lastError
    }

    package init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        runAtUnix = try container.decodeIfPresent(UInt64.self, forKey: .runAtUnix) ?? 0
        panel =
            try container.decodeIfPresent(DefaultPanelPreference.self, forKey: .panel) ?? .auto
        resolvedPanel =
            try container.decodeIfPresent(String.self, forKey: .resolvedPanel) ?? ""
        reclaimableBytes =
            try container.decodeIfPresent(UInt64.self, forKey: .reclaimableBytes) ?? 0
        itemCount = try container.decodeIfPresent(Int.self, forKey: .itemCount) ?? 0
        safeBytes = try container.decodeIfPresent(UInt64.self, forKey: .safeBytes) ?? 0
        cautionBytes = try container.decodeIfPresent(UInt64.self, forKey: .cautionBytes) ?? 0
        warnings = try container.decodeIfPresent([String].self, forKey: .warnings) ?? []
        dismissed = try container.decodeIfPresent(Bool.self, forKey: .dismissed) ?? false
        lastError = try container.decodeIfPresent(String.self, forKey: .lastError)
    }

    /// 是否超过 `max(intervalHours, 48)` 小时；时钟回拨不判过期。
    package func isExpired(now: UInt64, intervalHours: Int) -> Bool {
        guard now >= runAtUnix else { return false }
        let hours = UInt64(max(intervalHours, 48))
        return now - runAtUnix > hours * 3_600
    }

    /// 是否应在概览页显示为可操作提醒。
    package func isActionable(now: UInt64, intervalHours: Int) -> Bool {
        !dismissed && lastError == nil && itemCount > 0 && reclaimableBytes > 0
            && !isExpired(now: now, intervalHours: intervalHours)
    }
}

/// FFI 的 `{"snapshot": ...}` 包装。
package struct PendingPlanEnvelope: Codable, Equatable, Sendable {
    /// 内核返回的摘要；文件不存在时为 `nil`。
    package var snapshot: PendingPlanSnapshot?

    package init(snapshot: PendingPlanSnapshot?) {
        self.snapshot = snapshot
    }
}

/// 后台定时扫描代理状态。
package enum ScheduleAgentState: Equatable, Sendable {
    /// 未安装或已停用。
    case disabled
    /// 已注册并指向当前 App 内嵌的 `rinsed`。
    case active
    /// 当前不是打包后的 `.app`。
    case unavailable(String)
    /// 注册或停用失败。
    case failed(String)
}

/// 用户级定时任务生命周期管理协议。
package protocol ScheduleAgentManaging: Sendable {
    /// 按最新配置同步代理状态。
    func sync(schedule: ScheduleConfig) async -> ScheduleAgentState
    /// 查询当前代理状态，不修改磁盘。
    func currentState() async -> ScheduleAgentState
    /// 手动触发一次后台试跑。
    func runOnceNow() async throws
}

/// 无操作代理，供单测和默认依赖注入使用。
package struct NoopScheduleAgentManager: ScheduleAgentManaging {
    package init() {}
    package func sync(schedule: ScheduleConfig) async -> ScheduleAgentState { .disabled }
    package func currentState() async -> ScheduleAgentState { .disabled }
    package func runOnceNow() async throws {}
}
