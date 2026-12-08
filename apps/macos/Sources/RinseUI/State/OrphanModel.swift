import Foundation
import Observation
import RinseContract

/// 孤立残留扫描状态。
package enum OrphanScanPhase: Equatable, Sendable {
    /// 尚未扫描。
    case idle
    /// 正在扫描。
    case scanning
    /// 扫描完成。
    case done(OrphanScanReport)
    /// 扫描失败。
    case failed(String)
}

/// 孤立残留分组排序。
package enum OrphanSortOrder: String, CaseIterable, Identifiable, Sendable {
    /// 按体积。
    case size
    /// 按未变动天数；未知天数的组排最后。
    case age
    /// 按名称。
    case name

    /// 菜单身份。
    package var id: String { rawValue }

    /// 菜单文案。
    package var label: String {
        switch self {
        case .size: "按体积"
        case .age: "按未变动天数"
        case .name: "按名称"
        }
    }
}

/// 孤立残留审阅状态机：只读扫描、默认不勾选，所有勾选都由用户显式完成。
@MainActor
@Observable
package final class OrphanModel {
    /// 扫描状态。
    package private(set) var scanPhase: OrphanScanPhase = .idle
    /// 搜索文本。
    package var searchText = ""
    /// 排序方式。
    package var sortOrder: OrphanSortOrder = .size
    /// 当前选中分组。
    package private(set) var selectedGroupID: String?
    /// 已勾选条目；每次扫描完成后重置为空。
    package private(set) var checkedItemIDs: Set<String> = []

    @ObservationIgnored private let engine: any RinseEngine
    @ObservationIgnored private let home: @Sendable () async throws -> String

    /// 创建孤立残留状态机。
    package init(
        engine: any RinseEngine,
        home: @escaping @Sendable () async throws -> String
    ) {
        self.engine = engine
        self.home = home
    }

    /// 当前扫描报告。
    package var report: OrphanScanReport? {
        if case .done(let report) = scanPhase { return report }
        return nil
    }

    /// 全部孤立分组。
    package var groups: [OrphanGroup] {
        report?.groups ?? []
    }

    /// 搜索 + 排序后的分组。
    package var visibleGroups: [OrphanGroup] {
        let filtered =
            searchText.isEmpty
            ? groups
            : groups.filter {
                $0.inferredName.localizedCaseInsensitiveContains(searchText)
                    || ($0.inferredBundleID?.localizedCaseInsensitiveContains(searchText) ?? false)
            }
        return filtered.sorted { lhs, rhs in
            switch sortOrder {
            case .size:
                if lhs.totalBytes != rhs.totalBytes { return lhs.totalBytes > rhs.totalBytes }
                return lhs.inferredName.localizedStandardCompare(rhs.inferredName) == .orderedAscending
            case .age:
                let left = lhs.ageDays
                let right = rhs.ageDays
                switch (left, right) {
                case let (left?, right?):
                    if left != right { return left > right }
                case (nil, _?):
                    return false
                case (_?, nil):
                    return true
                case (nil, nil):
                    break
                }
                return lhs.inferredName.localizedStandardCompare(rhs.inferredName) == .orderedAscending
            case .name:
                return lhs.inferredName.localizedStandardCompare(rhs.inferredName) == .orderedAscending
            }
        }
    }

    /// 当前选中的分组。
    package var selectedGroup: OrphanGroup? {
        groups.first { $0.id == selectedGroupID }
    }

    /// 当前选中分组内已勾选的条目。
    package var checkedItems: [UninstallItem] {
        selectedGroup?.items.filter { checkedItemIDs.contains($0.id) } ?? []
    }

    /// 当前选中分组内已勾选的字节数。
    package var checkedBytes: UInt64 {
        checkedItems.reduce(0) { $0 + $1.bytes }
    }

    /// 某个组已勾选的条数；只有当前分组可能非零。
    package func checkedCount(in group: OrphanGroup) -> Int {
        guard group.id == selectedGroupID else { return 0 }
        return group.items.filter { checkedItemIDs.contains($0.id) }.count
    }

    /// 选中分组；切换分组时清空上一组的勾选，保证所见即所得。
    package func select(_ group: OrphanGroup) {
        guard selectedGroupID != group.id else { return }
        selectedGroupID = group.id
        checkedItemIDs = []
    }

    /// 切换当前分组内的单条勾选。
    package func toggleItem(_ id: String) {
        guard let group = selectedGroup, group.items.contains(where: { $0.id == id }) else {
            return
        }
        if checkedItemIDs.contains(id) {
            checkedItemIDs.remove(id)
        } else {
            checkedItemIDs.insert(id)
        }
    }

    /// 当前分组全选或取消。
    package func setGroup(_ groupID: String, checked: Bool) {
        guard groupID == selectedGroupID, let group = selectedGroup else { return }
        let ids = Set(group.items.map(\.id))
        if checked {
            checkedItemIDs.formUnion(ids)
        } else {
            checkedItemIDs.subtract(ids)
        }
    }

    /// 扫描孤立残留；完成后强制清空所有勾选，并默认选中第一组。
    package func scan() async {
        guard scanPhase != .scanning else { return }
        scanPhase = .scanning
        checkedItemIDs = []
        selectedGroupID = nil
        do {
            let home = try await home()
            let report = try await engine.scanOrphanResidues(home: home)
            scanPhase = .done(report)
            checkedItemIDs = []
            selectedGroupID = report.groups.first?.id
        } catch {
            scanPhase = .failed(error.localizedDescription)
        }
    }
}
