import RinseContract

/// 一次完成的扫描：计划，以及它是对着哪个扫描根做的。
package struct CompletedScan: Equatable, Sendable {
    /// 这次扫描的根；候选项的路径都在它之内。
    package let home: String
    package let plan: Plan
    /// 入选项的 id 集合，供结果表逐行标记。
    let selectedFindingIDs: Set<String>

    init(home: String, plan: Plan) {
        self.home = home
        self.plan = plan
        selectedFindingIDs = Set(plan.selected.map(\.findingID))
    }
}
