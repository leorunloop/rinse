import Foundation

/// 发往智能顾问的清理页脱敏候选摘要包（仅含路径末段、分类、风险、体积与未变动天数）。
package struct ScanAdvisorPacket: Codable, Equatable, Sendable {
    /// 单条清理候选的脱敏输入。
    package struct Item: Codable, Equatable, Sendable {
        /// 对应 `Finding.id`。
        package let findingID: String
        /// 已脱敏的相对展示路径。
        package let displayPath: String
        /// 所属分类短名（如「应用缓存」「包缓存」）。
        package let category: String
        /// 风险等级原始值（`safe` / `caution`）。
        package let risk: String
        /// 占用字节数。
        package let bytes: UInt64
        /// 最近一次变动距今天数；未知时为 `nil`。
        package let ageDays: UInt64?
        /// 是否属于规则默认勾选的建议清理项。
        package let isDefaultSelected: Bool
        /// 相较上一次扫描的显著增长字节数（无显著增长或首次扫描时为 `nil`）。
        package let deltaBytes: Int64?

        package init(
            findingID: String,
            displayPath: String,
            category: String,
            risk: String,
            bytes: UInt64,
            ageDays: UInt64?,
            isDefaultSelected: Bool,
            deltaBytes: Int64? = nil
        ) {
            self.findingID = findingID
            self.displayPath = displayPath
            self.category = category
            self.risk = risk
            self.bytes = bytes
            self.ageDays = ageDays
            self.isDefaultSelected = isDefaultSelected
            self.deltaBytes = deltaBytes
        }
    }

    /// 本次扫描总可释放字节数。
    package let totalReclaimableBytes: UInt64
    /// 待分析的候选发现列表（按体积倒序截断后的 Top 项）。
    package let items: [Item]

    package init(totalReclaimableBytes: UInt64, items: [Item]) {
        self.totalReclaimableBytes = totalReclaimableBytes
        self.items = items
    }

    /// 序列化为紧凑 JSON 供模型提示词直接嵌入。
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

/// 发往智能顾问的单条深度诊断脱敏包（含一层直接子项元数据抽样，绝不读取文件内容）。
package struct ScanSingleFindingPacket: Codable, Equatable, Sendable {
    /// 目录下一层直接子项的脱敏元数据抽样。
    package struct ChildSample: Codable, Equatable, Sendable {
        /// 子项名称（仅文件名或直接子目录名，不含绝对路径）。
        package let name: String
        /// 是否为子目录。
        package let isDirectory: Bool
        /// 单项字节数（文件取实际占用，子目录未递归展开时为 0）。
        package let bytes: UInt64
        /// 最近一次修改距今天数；未知时为 `nil`。
        package let ageDays: UInt64?

        package init(name: String, isDirectory: Bool, bytes: UInt64, ageDays: UInt64?) {
            self.name = name
            self.isDirectory = isDirectory
            self.bytes = bytes
            self.ageDays = ageDays
        }
    }

    /// 对应 `Finding.id`。
    package let findingID: String
    /// 已脱敏的相对展示路径。
    package let displayPath: String
    /// 所属分类名称。
    package let category: String
    /// 风险等级原始值（`safe` / `caution`）。
    package let risk: String
    /// 占用总字节数。
    package let bytes: UInt64
    /// 最近一次变动距今天数；未知时为 `nil`。
    package let ageDays: UInt64?
    /// 直接子项总数（用于判断目录规模）。
    package let immediateChildCount: Int
    /// 一层直接子项抽样列表（最多 12 项）。
    package let childSamples: [ChildSample]
    /// 直接子文件扩展名分布统计（最多 8 种）。
    package let extensionCounts: [String: Int]

    package init(
        findingID: String,
        displayPath: String,
        category: String,
        risk: String,
        bytes: UInt64,
        ageDays: UInt64?,
        immediateChildCount: Int,
        childSamples: [ChildSample],
        extensionCounts: [String: Int]
    ) {
        self.findingID = findingID
        self.displayPath = displayPath
        self.category = category
        self.risk = risk
        self.bytes = bytes
        self.ageDays = ageDays
        self.immediateChildCount = immediateChildCount
        self.childSamples = childSamples
        self.extensionCounts = extensionCounts
    }

    /// 序列化为紧凑 JSON 供单条深度诊断提示词使用。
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

/// 智能顾问对单条清理项的处置建议等级。
package enum ScanAdviceTier: String, Codable, Equatable, Sendable {
    /// 零副作用残留（如更新器暂存包、旧迁移缓存、过期日志），删后不重建。
    case zeroSideEffect = "zero_side_effect"
    /// 常规可重建缓存（如浏览器缓存），删后短期内会按需重建。
    case rebuildableCache = "rebuildable_cache"
    /// 近期活跃开发依赖或包仓库，建议保留以避免重新全量下载。
    case keepActive = "keep_active"
}

/// 智能顾问对单条清理候选的人话说明与分层标签。
package struct ScanFindingAdvice: Codable, Equatable, Sendable {
    /// 对应 `Finding.id`。
    package let findingID: String
    /// 一句话副标题（如「Chrome 网页缓存 · 删后短期重下」）。
    package let subtitle: String
    /// 清理副作用分级。
    package let tier: ScanAdviceTier
    /// 单条深度诊断返回的展开说明（基于子目录元数据抽样，可选）。
    package let detail: String?

    package init(
        findingID: String,
        subtitle: String,
        tier: ScanAdviceTier,
        detail: String? = nil
    ) {
        self.findingID = findingID
        self.subtitle = subtitle
        self.tier = tier
        self.detail = detail
    }
}

/// 可一键联动清理页勾选框的策略胶囊。
package struct ScanAdvisorStrategy: Identifiable, Equatable, Sendable {
    /// 策略稳定标识。
    package let id: String
    /// 胶囊标题（如「仅清零副作用」「保留开发缓存」）。
    package let title: String
    /// 选中该策略时要勾选的 `Finding.id` 集合。
    package let findingIDs: [String]
    /// 对应条目的累计字节数。
    package let bytes: UInt64

    package init(id: String, title: String, findingIDs: [String], bytes: UInt64) {
        self.id = id
        self.title = title
        self.findingIDs = findingIDs
        self.bytes = bytes
    }
}

/// 清理页智能顾问分析结果：一句总览摘要 + 逐行副标题与分级建议。
package struct ScanAdvisorResult: Equatable, Sendable {
    /// 表头上方一句话核心摘要。
    package let summary: String
    /// 按 `Finding.id` 索引的单行副标题与分级建议。
    package let adviceByFindingID: [String: ScanFindingAdvice]

    package init(
        summary: String,
        adviceByFindingID: [String: ScanFindingAdvice]
    ) {
        self.summary = summary
        self.adviceByFindingID = adviceByFindingID
    }
}
