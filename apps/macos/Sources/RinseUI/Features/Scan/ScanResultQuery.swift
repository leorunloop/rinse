import Foundation
import RinseContract

/// 扫描结果页的三段视角切换（对应当前档位建议、全部发现与已过滤明细）。
package enum ScanResultTab: CaseIterable, Equatable, Sendable {
    case selected
    case all
    case skipped
}

/// 扫描结果页右侧三段标签在当前左栏范围下的条目计数。
package struct ScanTabCounts: Equatable, Sendable {
    package let selected: Int
    package let all: Int
    package let skipped: Int
}

/// 已过滤条目明细：将 `SkipNote`（路径 + 原因）关联到对应的 `Finding`，以支持分域统计与排序展示。
package struct SkippedFindingItem: Equatable, Identifiable, Sendable {
    package let id: String
    package let path: String?
    package let reason: String
    package let finding: Finding?
    package let category: ScanResultCategory

    package var bytes: UInt64 { finding?.bytes ?? 0 }
    package var ageDays: UInt64? { finding?.ageDays }
}

/// 扫描发现列表排序方式。
package enum ScanResultSort: CaseIterable, Equatable, Sendable {
    /// 按体积降序（同体积按路径升序稳定兜底）。
    case bytesDescending
    /// 按未变动天数降序（最久优先；`ageDays == nil` 排末尾，同值按体积降序兜底）。
    case ageDaysDescending

    package var label: String {
        switch self {
        case .bytesDescending: return "按体积"
        case .ageDaysDescending: return "按未变动天数"
        }
    }
}

/// 扫描结果筛选、域汇总与排序查询状态（纯值类型逻辑，供视图与单元测试共用）。
///
/// 这里只有状态与对外入口；所有归类、聚合与排序都来自
/// `ScanResultQuery+Snapshot.swift` 里那一套单次归一化核心，不存在第二份平行写法。
package struct ScanResultQuery: Equatable, Sendable {
    package var tab: ScanResultTab
    package var selectedCategory: ScanResultCategory?
    package var sort: ScanResultSort

    package init(
        tab: ScanResultTab = .selected,
        selectedCategory: ScanResultCategory? = nil,
        sort: ScanResultSort = .bytesDescending
    ) {
        self.tab = tab
        self.selectedCategory = selectedCategory
        self.sort = sort
    }

    // MARK: 对外查询入口

    /// 当前视角下的原始发现集合（不含域过滤与排序；`skipped` 返回空）。
    package func baseFindings(in scan: CompletedScan) -> [Finding] {
        let analysis = analysis(in: scan)
        switch tab {
        case .selected: return analysis.selectedFindings
        case .all: return analysis.allFindings
        case .skipped: return []
        }
    }

    /// 左侧导览栏消费的当前视角基准集合（建议清理 / 全部发现）。
    package func railFindings(in scan: CompletedScan) -> [Finding] {
        let analysis = analysis(in: scan)
        switch tab {
        case .selected: return analysis.selectedFindings
        case .all: return analysis.allFindings
        case .skipped: return analysis.skippedItems.compactMap(\.finding)
        }
    }

    package func railTotalBytes(in scan: CompletedScan) -> UInt64 {
        railItems(in: scan).reduce(UInt64(0)) { $0.saturatingAdding($1.bytes) }
    }

    package func railTotalCount(in scan: CompletedScan) -> Int {
        railItems(in: scan).count
    }

    /// 右侧顶部三段标签在当前左侧选中扫描域下的实时计数。
    package func tabCounts(in scan: CompletedScan) -> ScanTabCounts {
        counts(from: analysis(in: scan))
    }

    /// 按核心五大扫描域聚合统计（仅当存在域外发现项时追加「其他项目」行）。
    package func domainSummaries(in scan: CompletedScan) -> [ScanDomainSummary] {
        summarize(items: railItems(in: scan), panel: scan.plan.panel)
    }

    /// 顶部构成条与内联图例始终锚定在「建议清理」口径，与上方可回收总字节保持一致。
    package func compositionSegments(in scan: CompletedScan) -> [ScanDomainSummary] {
        let selected = analysis(in: scan).classified.filter(\.isSelected)
        return summarize(items: byteItems(selected), panel: scan.plan.panel).filter { $0.bytes > 0 }
    }

    /// 经由扫描域过滤与排序后的发现列表（用于「建议清理」与「全部发现」）。
    package func filteredFindings(in scan: CompletedScan) -> [Finding] {
        let analysis = analysis(in: scan)
        let base: [ClassifiedFinding] =
            switch tab {
            case .selected: analysis.classified.filter(\.isSelected)
            case .all: analysis.classified
            case .skipped: []
            }
        return sortedFindings(filterFindings(base, to: selectedCategory)).map(\.finding)
    }

    /// 经由扫描域过滤与排序后的已过滤条目列表（用于「已过滤」标签）。
    package func filteredSkippedItems(in scan: CompletedScan) -> [SkippedFindingItem] {
        sortedSkippedItems(filterSkipped(analysis(in: scan).skippedItems, to: selectedCategory))
    }

    /// 把 `plan.skipped` 关联回非选中 `Finding`，同时产出供「全部发现」使用的跳过原因映射。
    package func resolvedSkipped(in scan: CompletedScan) -> (
        items: [SkippedFindingItem],
        reasonByFindingID: [String: String]
    ) {
        let analysis = analysis(in: scan)
        return (analysis.skippedItems, analysis.reasonByFindingID)
    }

    /// 指定域在「全部发现」视角下共有多少条目（供局部空态提供直达切换）。
    package func allFindingCount(for category: ScanResultCategory, in scan: CompletedScan) -> Int {
        analysis(in: scan).classified.count { $0.category == category }
    }

    package func maxBytes(in findings: [Finding]) -> UInt64 {
        findings.map(\.bytes).max() ?? 0
    }

    package func maxSkippedBytes(in items: [SkippedFindingItem]) -> UInt64 {
        items.map(\.bytes).max() ?? 0
    }

    // MARK: 状态变更

    /// 切换右侧视角（建议清理 / 全部发现 / 已过滤），保留左侧当前选中的扫描域。
    package mutating func selectTab(_ newTab: ScanResultTab, in scan: CompletedScan) {
        tab = newTab
        reconcile(with: scan)
    }

    /// 在左栏或顶部构成条切换扫描域筛选，双向保留当前右侧视角。
    package mutating func selectCategory(_ category: ScanResultCategory?, in scan: CompletedScan) {
        selectedCategory = category
    }

    /// 重新扫描或切换视角后校准选择：5 大常驻域保留，仅当「其他项目」在当前视角消失时重置回全部。
    package mutating func reconcile(with scan: CompletedScan) {
        guard selectedCategory == .other else { return }
        if !railItems(in: scan).contains(where: { $0.category == .other }) {
            selectedCategory = nil
        }
    }
}
