import Foundation
import RinseContract

/// 扫描结果列表里的一行发现：域归类、入选状态、相对体积与跳过原因都在构建快照时一次算好。
///
/// 视图只读这些字段，不再在 `ForEach` 的每一行里重复调用 `ScanDomain.classify`
/// 或去字典里查原因。
package struct ScanFindingRowItem: Identifiable, Equatable, Sendable {
    package let finding: Finding
    package let category: ScanResultCategory
    package let isSelected: Bool
    /// 仅「全部发现」视角下未入选项才有值，用于行内「已过滤」徽章与悬停说明。
    package let skipReason: String?
    /// 相对当前列表最大体积的比例（0…1），驱动行内体积微光底宽度。
    package let relativeShare: Double
    /// 用户是否勾选了要清理这一条。
    package let isChecked: Bool
    /// 这一条是否已经被移入废纸篓（置灰、禁止再次勾选）。
    package let isCleaned: Bool

    package var id: String { finding.id }
}

/// 扫描结果「已过滤」列表里的一行：同样预置好相对体积，避免视图重复求最大值。
package struct ScanSkippedRowItem: Identifiable, Equatable, Sendable {
    package let item: SkippedFindingItem
    /// 相对当前列表最大体积的比例（0…1）。
    package let relativeShare: Double

    package var id: String { item.id }
}

/// 扫描结果页一次性的派生状态快照。
///
/// 页面上每一处展示（顶部构成条、左栏统计、三段标签计数、两个列表、局部空态计数）
/// 都由这一个值提供。构建只做一次遍历与几次排序，``ScanResultsView`` 的 `body`
/// 与 `ForEach` 只读字段，渲染期不再重算分类、字典与合计。
package struct ScanResultsSnapshot: Equatable, Sendable {
    /// 顶部构成条与图例（始终锚定「建议清理」口径）。
    package let compositionSegments: [ScanDomainSummary]
    /// 左栏分域统计（跟随当前视角）。
    package let domainSummaries: [ScanDomainSummary]
    package let railTotalBytes: UInt64
    package let railTotalCount: Int
    /// 右侧三段标签在当前左栏范围下的计数。
    package let tabCounts: ScanTabCounts
    /// 「建议清理」/「全部发现」列表行（已过滤列表走 ``skippedRows``）。
    package let findingRows: [ScanFindingRowItem]
    /// 「已过滤」列表行。
    package let skippedRows: [ScanSkippedRowItem]
    /// 当前选中域在「全部发现」中的条目数，供局部空态给出直达切换。
    package let allCategoryCountForEmptyState: Int
    /// 「已过滤」视角下是否存在可排序（能关联回 `Finding`）的条目。
    package let hasSortableSkipped: Bool
    /// 当前列表的体积极值；仅在列表为空时为 0。
    package let maxBytes: UInt64
    /// 当前左栏范围下「已勾选且尚未清理」的条目数与字节合计。
    package let pendingCount: Int
    package let pendingBytes: UInt64
    /// 全部已勾选待清理项对应的 ``ApplyItem``，顺序即执行顺序。
    package let pendingItems: [ApplyItem]
    /// 当前左栏范围下是否还有可勾选的 `Safe` 项（表头「全选」按钮用）。
    package let canSelectAllSafe: Bool
    /// 当前范围下 `Safe` 项是否已经全被勾上。
    package let allSafeAreChecked: Bool

    package var hasFindings: Bool { !findingRows.isEmpty }
    package var hasSkippedRows: Bool { !skippedRows.isEmpty }
    /// 有没有东西可清理。
    package var hasPending: Bool { pendingCount > 0 }
}

/// 一条已完成域归类的发现：归类与入选状态在归一化时只算一次，之后所有统计复用它。
struct ClassifiedFinding {
    let finding: Finding
    let category: ScanResultCategory
    let isSelected: Bool
}

/// 一次归一化的全部中间结果：`ScanResultsSnapshot` 与各对外查询方法共用这一份。
struct ScanFindingsAnalysis {
    /// `plan.findings` 的完整归类结果（顺序与内核返回一致）。
    let classified: [ClassifiedFinding]
    /// `plan.skipped` 关联回 `Finding` 后的明细，以及按 finding id 索引的跳过原因。
    let skippedItems: [SkippedFindingItem]
    let reasonByFindingID: [String: String]

    var allFindings: [Finding] { classified.map(\.finding) }
    var selectedFindings: [Finding] { classified.filter(\.isSelected).map(\.finding) }
}
