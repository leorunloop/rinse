import Foundation

/// 发往 AI 引擎（或离线启发式引擎）的最小脱敏上下文快照。
///
/// 严格不包含任何用户文件内容；开启路径脱敏时所有主目录前缀均替换为 `~`。
package struct AdvisorContextPacket: Codable, Equatable, Sendable {
    /// 脱敏后的单条候选发现摘要。
    package struct FindingDigest: Codable, Equatable, Sendable {
        /// 发现项唯一标识。
        package let id: String
        /// 脱敏后的路径或名称。
        package let displayPath: String
        /// 字节数。
        package let bytes: UInt64
        /// 类型标识。
        package let kind: String
        /// 风险等级标识。
        package let risk: String
        /// 所属目标名称。
        package let targetName: String

        package init(
            id: String,
            displayPath: String,
            bytes: UInt64,
            kind: String,
            risk: String,
            targetName: String
        ) {
            self.id = id
            self.displayPath = displayPath
            self.bytes = bytes
            self.kind = kind
            self.risk = risk
            self.targetName = targetName
        }
    }

    /// 脱敏后的进程资源占用摘要。
    package struct ProcessDigest: Codable, Equatable, Sendable {
        /// 进程名。
        package let name: String
        /// 常驻内存字节数。
        package let memoryBytes: UInt64
        /// CPU 占用百分比。
        package let cpuPercent: Double

        package init(name: String, memoryBytes: UInt64, cpuPercent: Double) {
            self.name = name
            self.memoryBytes = memoryBytes
            self.cpuPercent = cpuPercent
        }
    }

    /// 磁盘总容量字节数。
    package let diskTotalBytes: UInt64
    /// 磁盘已用字节数。
    package let diskUsedBytes: UInt64
    /// 磁盘可用字节数（important-usage 口径）。
    package let diskAvailableBytes: UInt64
    /// 磁盘可清除空间字节数。
    package let diskPurgeableBytes: UInt64
    /// 内存总字节数。
    package let memoryTotalBytes: UInt64
    /// 内存压力等级标识。
    package let memoryPressure: String
    /// Swap 已用字节数。
    package let swapUsedBytes: UInt64
    /// 当前是否具备完全磁盘访问权限。
    package let hasFullDiskAccess: Bool
    /// 已配置的全局排除路径（已脱敏）。
    package let excludedPaths: [String]
    /// 最近一次扫描得到的 Top 候选发现摘要。
    package let topFindings: [FindingDigest]
    /// 当前内存占用靠前的进程摘要。
    package let topMemoryProcesses: [ProcessDigest]

    package init(
        diskTotalBytes: UInt64 = 0,
        diskUsedBytes: UInt64 = 0,
        diskAvailableBytes: UInt64 = 0,
        diskPurgeableBytes: UInt64 = 0,
        memoryTotalBytes: UInt64 = 0,
        memoryPressure: String = "normal",
        swapUsedBytes: UInt64 = 0,
        hasFullDiskAccess: Bool = false,
        excludedPaths: [String] = [],
        topFindings: [FindingDigest] = [],
        topMemoryProcesses: [ProcessDigest] = []
    ) {
        self.diskTotalBytes = diskTotalBytes
        self.diskUsedBytes = diskUsedBytes
        self.diskAvailableBytes = diskAvailableBytes
        self.diskPurgeableBytes = diskPurgeableBytes
        self.memoryTotalBytes = memoryTotalBytes
        self.memoryPressure = memoryPressure
        self.swapUsedBytes = swapUsedBytes
        self.hasFullDiskAccess = hasFullDiskAccess
        self.excludedPaths = excludedPaths
        self.topFindings = topFindings
        self.topMemoryProcesses = topMemoryProcesses
    }

    /// 序列化为格式化 JSON，供脱敏预览浮层与模型上下文共用。
    package func prettyPrintedJSON() -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(self),
            let text = String(data: data, encoding: .utf8)
        else {
            return "{}"
        }
        return text
    }
}

/// 未来 Pro 授权按功能点控制的特性标识（当前免费阶段全部放行）。
package enum EntitlementFeature: String, Equatable, Sendable {
    /// AI 深度诊断顾问。
    case aiAdvisor
    /// 下载与桌面智能整理。
    case smartOrganize
    /// 只读 MCP 外部接入。
    case readOnlyMCP
}

/// Pro 权益闸门协议：现阶段注入全放行实现，未来切 Pro 时无侵入切换 License 校验。
package protocol EntitlementGate: Sendable {
    /// 判断指定特性当前是否已解锁。
    func isUnlocked(_ feature: EntitlementFeature) -> Bool
}

/// 当前免费阶段默认实现：全部能力完全开放。
package struct FreeBetaEntitlementGate: EntitlementGate {
    package init() {}

    package func isUnlocked(_ feature: EntitlementFeature) -> Bool {
        true
    }
}

/// API Key 安全存储协议（真实实现落在 `RinseAI` 的 macOS Keychain）。
package protocol AdvisorCredentialStore: Sendable {
    /// 读取指定供应商的原始密钥；不存在时返回 `nil`。
    func loadKey(for providerID: String) -> String?
    /// 保存或更新指定供应商的密钥。
    func saveKey(_ key: String, for providerID: String) throws
    /// 删除指定供应商的密钥。
    func deleteKey(for providerID: String) throws
    /// 返回脱敏展示串（如 `sk-o••••9a2f`）；无密钥时返回 `nil`。
    func maskedKey(for providerID: String) -> String?
}

/// 非敏感顾问配置持久化协议。
package protocol AdvisorConfigStore: Sendable {
    /// 加载当前顾问配置；文件不存在时返回默认安全态。
    func load() -> AdvisorConfig
    /// 原子保存非敏感顾问配置。
    func save(_ config: AdvisorConfig) throws
}

/// 顾问推理与供应商连通性网关协议，供 `RinseUI` 通过依赖注入与单测假桩解耦网络层。
package protocol AdvisorGateway: Sendable {
    /// 验证供应商配置与密钥是否可用，并返回往返延迟与清晰诊断。
    func testConnection(
        provider: AIProviderConfig,
        apiKey: String?
    ) async -> AIConnectionTestResult

    /// 拉取供应商 `/models` 可用模型列表；不支持或失败时抛出可读错误。
    func fetchModels(
        provider: AIProviderConfig,
        apiKey: String?
    ) async throws -> [String]

    /// 执行一次诊断（`provider == nil` 时走内置离线启发式引擎）。
    func diagnose(
        query: String,
        packet: AdvisorContextPacket,
        homePath: String,
        provider: AIProviderConfig?,
        apiKey: String?
    ) async throws -> AdvisorDiagnosisResult

    /// 对空间透视列表或单条文件/目录给出「建议删除 / 建议保留 / 需确认」三态裁决。
    func analyzeSpace(
        packet: SpaceAnalysisPacket,
        provider: AIProviderConfig?,
        apiKey: String?
    ) async throws -> [SpaceEntryVerdict]

    /// 对重复文件组给出「整组可删 / 留一删余 / 整组保留 / 需确认」组级裁决。
    func analyzeDuplicates(
        packet: SpaceDuplicateAnalysisPacket,
        provider: AIProviderConfig?,
        apiKey: String?
    ) async throws -> [SpaceDuplicateGroupVerdict]

    /// 对清理页候选列表进行影响说明与清理策略分组（未配置供应商时抛出错误，不做离线兜底）。
    func analyzeScanFindings(
        packet: ScanAdvisorPacket,
        provider: AIProviderConfig?,
        apiKey: String?
    ) async throws -> ScanAdvisorResult

    /// 对清理页单条候选结合一层子目录元数据抽样进行深度诊断（未配置供应商时抛出错误）。
    func analyzeSingleScanFinding(
        packet: ScanSingleFindingPacket,
        provider: AIProviderConfig?,
        apiKey: String?
    ) async throws -> ScanFindingAdvice
}
