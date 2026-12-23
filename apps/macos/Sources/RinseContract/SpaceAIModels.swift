import Foundation

/// AI 对单条文件或目录的处置建议。
package enum SpaceVerdictKind: String, Codable, Equatable, Sendable {
    /// 可安全删除（可自动重建的缓存、已完成安装包、已卸载应用残留、构建产物等）。
    case delete
    /// 建议保留（个人创作、在用应用数据、受系统保护或仅存云端）。
    case keep
    /// 需人工确认（归档包、大视频、未知个人工程等，不替用户猜业务价值）。
    case review
}

/// 喂给模型的单条脱敏空间条目摘要。
package struct SpaceAnalysisItemInput: Codable, Equatable, Sendable {
    /// 大目录下的前若干主要子项摘要，帮助模型看清目录内部构成。
    package struct ChildDigest: Codable, Equatable, Sendable {
        /// 子项名称。
        package let name: String
        /// 类型标识（`"dir"` 或 `"file"`）。
        package let kind: String
        /// 物理占用字节数。
        package let allocBytes: UInt64

        package init(name: String, kind: String, allocBytes: UInt64) {
            self.name = name
            self.kind = kind
            self.allocBytes = allocBytes
        }
    }

    /// 当前会话内的条目节点 ID。
    package let entryID: UInt32
    /// 脱敏后的路径（主目录前缀已替换为 `~`）。
    package let displayPath: String
    /// 类型标识（`"dir"` 或 `"file"`）。
    package let kind: String
    /// 物理占用字节数。
    package let allocBytes: UInt64
    /// 目录包含的子项总数（文件为 0）。
    package let itemCount: UInt32
    /// 距离最后一次修改的天数；未知时为 `nil`。
    package let modifiedDaysAgo: UInt64?
    /// 语义标签（如 `buildArtifact`、`installerArchive`、`dataless`、`protected`）。
    package let tags: [String]
    /// 是否受系统或内核保护。
    package let isProtected: Bool
    /// 受保护原因（若有）。
    package let protectedReason: String?
    /// 若为大目录，附带体积最大的前若干子项。
    package let topChildren: [ChildDigest]
    /// 同系列多版本或同目录兄弟项对比提示（用于识别「留新删旧」）。
    package let siblingNote: String?

    package init(
        entryID: UInt32,
        displayPath: String,
        kind: String,
        allocBytes: UInt64,
        itemCount: UInt32,
        modifiedDaysAgo: UInt64?,
        tags: [String],
        isProtected: Bool,
        protectedReason: String? = nil,
        topChildren: [ChildDigest] = [],
        siblingNote: String? = nil
    ) {
        self.entryID = entryID
        self.displayPath = displayPath
        self.kind = kind
        self.allocBytes = allocBytes
        self.itemCount = itemCount
        self.modifiedDaysAgo = modifiedDaysAgo
        self.tags = tags
        self.isProtected = isProtected
        self.protectedReason = protectedReason
        self.topChildren = topChildren
        self.siblingNote = siblingNote
    }
}

/// 喂给模型的空间分析脱敏上下文包（不含任何文件内容）。
package struct SpaceAnalysisPacket: Codable, Equatable, Sendable {
    /// 当前视图名称（脱敏后的目录路径或视角名称）。
    package let viewTitle: String
    /// 当前列表的总物理占用字节数。
    package let totalViewBytes: UInt64
    /// 本次送审条目占当前列表总空间的百分比（0–100）。
    package let analyzedCoveragePercent: Double
    /// 本机已安装应用名称列表（分析 `~/Library`、`~/Downloads` 或安装包时填充）。
    package let installedAppNames: [String]
    /// 全局排除路径列表（已脱敏）。
    package let excludedPaths: [String]
    /// 待分析的脱敏条目集合（按体积降序，批量最多 25 项，单条深度解读为 1 项）。
    package let items: [SpaceAnalysisItemInput]

    package init(
        viewTitle: String,
        totalViewBytes: UInt64,
        analyzedCoveragePercent: Double,
        installedAppNames: [String] = [],
        excludedPaths: [String] = [],
        items: [SpaceAnalysisItemInput]
    ) {
        self.viewTitle = viewTitle
        self.totalViewBytes = totalViewBytes
        self.analyzedCoveragePercent = analyzedCoveragePercent
        self.installedAppNames = installedAppNames
        self.excludedPaths = excludedPaths
        self.items = items
    }

    /// 序列化为紧凑 JSON 文本供模型消费。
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

/// 经过本地硬护栏校验后的单条空间处置裁决。
package struct SpaceEntryVerdict: Identifiable, Codable, Equatable, Sendable {
    /// Identifiable 唯一标识，直接复用空间条目节点 ID。
    package var id: UInt32 { entryID }
    /// 对应当前空间会话中的条目 ID。
    package let entryID: UInt32
    /// 最终裁决结果（已过本地硬护栏覆写）。
    package let verdict: SpaceVerdictKind
    /// 一句话说明这是什么文件或目录。
    package let whatIsIt: String
    /// 一句话说明删除后的影响或建议动作。
    package let impact: String
    /// 删除后是否可由系统或工具自动重建。
    package let canRebuild: Bool
    /// 问题分类短标签（如「旧安装包」「旧版本」「缓存与更新包」「构建产物」），用于顶部聚合清理方案。
    package let category: String?
    /// 当裁决为 `review` 时给出的可执行判断条件（如「若不再剪辑该视频可删」）。
    package let decisionHint: String?
    /// 是否由本地确定性硬护栏强制锁定。
    package let guardedByLocalRule: Bool
    /// 本地护栏锁定说明（未触发硬护栏时为 `nil`）。
    package let guardReason: String?
    /// 是否来自离线规则引擎（用于在检查器里轻提示可升级远程模型）。
    package let isOfflineHeuristic: Bool

    package init(
        entryID: UInt32,
        verdict: SpaceVerdictKind,
        whatIsIt: String,
        impact: String,
        canRebuild: Bool,
        category: String? = nil,
        decisionHint: String? = nil,
        guardedByLocalRule: Bool = false,
        guardReason: String? = nil,
        isOfflineHeuristic: Bool = false
    ) {
        self.entryID = entryID
        self.verdict = verdict
        self.whatIsIt = whatIsIt
        self.impact = impact
        self.canRebuild = canRebuild
        self.category = category
        self.decisionHint = decisionHint
        self.guardedByLocalRule = guardedByLocalRule
        self.guardReason = guardReason
        self.isOfflineHeuristic = isOfflineHeuristic
    }
}
