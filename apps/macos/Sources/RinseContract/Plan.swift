// `plan` 载荷（`rinse_scan_json`，与 `rinse plan --json` 同一份）里界面用到的部分。
// 没用到的字段不声明：契约允许消费方忽略它们。
//
// 字段含义以 Rust 侧 `rinse-core` 的 `Plan` 为准。键名由 ContractCodec 统一从 snake_case 转成
// 驼峰再匹配，所以属性名与转换结果不同的地方，`CodingKeys` 里写的是转换之后的名字。

/// 清理计划：扫描到的候选项、本档位入选了哪些、其余为什么没入选。
package struct Plan: Decodable, Equatable, Sendable {
    /// 本次计划最终生效的档位。
    package let panel: PlanPanel
    /// 计划生成时间（Unix 秒，UTC）；取不到时钟时为 0。
    package let generatedAtUnix: UInt64
    /// 全部候选项，含未入选的。
    package let findings: [Finding]
    /// 本档位会处理的项。
    package let selected: [SelectedItem]
    /// 未入选的项与原因；与 `selected` 合起来覆盖全部候选。
    package let skipped: [SkipNote]
    /// 入选项的字节之和；嵌套去重后不重复计数。
    package let reclaimableBytes: UInt64
    /// 档位是怎么定下来的：用户指定，还是内核按磁盘与内存状态选的。
    package let dispatch: DispatchTrace
    /// 本次扫描的统计：遍历了多少、用了多久、结果是否完整。
    package let scan: ScanStats

    /// 可回收量只是下界：有目录读不到，或者时限内没扫完。展示时必须写成「至少」。
    package var isLowerBound: Bool {
        scan.isPartial || scan.unreadableDirs > 0
    }

    package init(
        panel: PlanPanel,
        generatedAtUnix: UInt64,
        findings: [Finding],
        selected: [SelectedItem],
        skipped: [SkipNote],
        reclaimableBytes: UInt64,
        dispatch: DispatchTrace,
        scan: ScanStats
    ) {
        self.panel = panel
        self.generatedAtUnix = generatedAtUnix
        self.findings = findings
        self.selected = selected
        self.skipped = skipped
        self.reclaimableBytes = reclaimableBytes
        self.dispatch = dispatch
        self.scan = scan
    }
}

/// 一个可回收的候选项。
package struct Finding: Decodable, Equatable, Identifiable, Sendable {
    /// 稳定 id（`{target}-{fnv1a64:016x}`）：同一路径每次相同，可跨次对照。
    package let id: String
    /// 绝对路径。
    package let path: String
    /// 属于哪一类垃圾。
    package let kind: EntryKind
    /// 这一项（文件，或整棵子树）的总字节数。
    package let bytes: UInt64
    /// 删掉这一项的代价：从只会变慢，到会丢用户数据。
    package let risk: Risk
    /// 距最后一次变动的天数；无法得知时为 `nil`。
    package let ageDays: UInt64?
    /// 内核写的补充说明。子项多为「N 个文件」，目标根是这一类的用途说明。
    ///
    /// 它**不参与任何逻辑判断**：只用来告诉用户「这一堆是什么、删了会怎样」。
    package let note: String
}

/// 计划里入选的一项。
package struct SelectedItem: Decodable, Equatable, Sendable {
    /// 对应 ``Finding/id``。
    package let findingID: String

    private enum CodingKeys: String, CodingKey {
        case findingID = "findingId"
    }
}

/// 没有入选的一项及其原因。
package struct SkipNote: Decodable, Equatable, Sendable {
    /// 被跳过的候选路径（新版内核载荷会提供；测试夹具缺省时为 `nil`）。
    package let path: String?
    /// 给人看的原因。不要解析这句话做逻辑。
    package let reason: String

    package init(path: String? = nil, reason: String) {
        self.path = path
        self.reason = reason
    }
}

/// 选档留痕：这次的档位是怎么定的。
package struct DispatchTrace: Decodable, Equatable, Sendable {
    /// 给人看的选档理由，至少一条。
    package let reasons: [String]
}

/// 一次扫描的总体统计。
package struct ScanStats: Decodable, Equatable, Sendable {
    /// 各目标的文件数之和。
    package let files: UInt64
    /// 各目标遍历耗时之和（毫秒）。
    package let elapsedMs: UInt64
    /// 这次用的是哪个遍历实现：快路径、参考实现，还是本 App 不认识的取值。
    package let walker: WalkerKind
    /// 因时间预算提前收尾时为 `true`，结果不完整。
    package let isPartial: Bool
    /// 读不到的目录数。
    package let unreadableDirs: UInt64

    private enum CodingKeys: String, CodingKey {
        case files
        case elapsedMs
        case walker
        case isPartial = "partial"
        case unreadableDirs
    }

    package init(
        files: UInt64,
        elapsedMs: UInt64,
        walker: WalkerKind,
        isPartial: Bool,
        unreadableDirs: UInt64
    ) {
        self.files = files
        self.elapsedMs = elapsedMs
        self.walker = walker
        self.isPartial = isPartial
        self.unreadableDirs = unreadableDirs
    }
}

/// 风险等级。
package enum Risk: String, LenientDecodable {
    /// 删了只会让下次变慢。
    case safe
    /// 删了会丢历史或状态，但可重建。
    case caution
    /// 会丢用户数据，必须显式确认。
    case high
    /// 本 App 不认识的取值。不能当成安全。
    case unknown
}

/// 候选项属于哪类垃圾。
package enum EntryKind: String, LenientDecodable {
    case cache
    case log
    case savedState = "saved_state"
    case derivedData = "derived_data"
    case archive
    case deviceSupport = "device_support"
    case trash
    case largeFile = "large_file"
    case uninstallResidue = "uninstall_residue"
    case other
    /// 本 App 不认识的取值。
    case unknown
}

/// 这次扫描用的是哪个遍历实现。
package enum WalkerKind: String, LenientDecodable {
    /// `getattrlistbulk` 快路径。
    case fast
    /// `walkdir` 参考实现。
    case portable
    /// 本 App 不认识的取值。
    case unknown
}

/// 计划结果里最终生效的档位（不含 `auto`；不认识的取值落到 `unknown`）。
package enum PlanPanel: String, LenientDecodable {
    case quick
    case standard
    case heavy
    case delicate
    /// 本 App 不认识的取值。
    case unknown
}
