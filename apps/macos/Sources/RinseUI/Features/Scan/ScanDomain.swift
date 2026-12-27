import RinseContract
import SwiftUI

/// 扫描页与结果页共用的五大物理文件域。
package enum ScanDomain: String, CaseIterable, Identifiable, Hashable, Sendable {
    case appCaches
    case pkgCaches
    case logs
    case devArtifacts
    case savedState

    package var id: String { rawValue }

    /// 扫描进行中 3×2 卡片网格顺序（保持既有舞台与动效排布一致）。
    static let progressOrder: [ScanDomain] = [
        .appCaches,
        .logs,
        .devArtifacts,
        .pkgCaches,
        .savedState,
    ]

    /// 结果页左栏与构成条展示顺序：高频可清域置前，扩展分析域紧随。
    package static let resultOrder: [ScanDomain] = [
        .appCaches,
        .pkgCaches,
        .logs,
        .devArtifacts,
        .savedState,
    ]

    package var title: String {
        switch self {
        case .appCaches: return "应用与系统缓存"
        case .pkgCaches: return "包管理器缓存"
        case .logs: return "系统与应用日志"
        case .devArtifacts: return "开发构建产物"
        case .savedState: return "窗口恢复状态"
        }
    }

    /// 明细行「全部」视角下的紧凑短标签。
    package var shortLabel: String {
        switch self {
        case .appCaches: return "应用缓存"
        case .pkgCaches: return "包缓存"
        case .logs: return "系统日志"
        case .devArtifacts: return "开发产物"
        case .savedState: return "恢复状态"
        }
    }

    package var icon: String {
        switch self {
        case .appCaches: return "internaldrive"
        case .pkgCaches: return "shippingbox"
        case .logs: return "doc.text"
        case .devArtifacts: return "hammer"
        case .savedState: return "app.dashed"
        }
    }

    package var scope: String {
        switch self {
        case .appCaches: return "~/Library/Caches"
        case .pkgCaches: return "Homebrew · npm · Cargo"
        case .logs: return "~/Library/Logs"
        case .devArtifacts: return "DerivedData · Archives"
        case .savedState: return "Saved Application State"
        }
    }

    var color: Color {
        switch self {
        case .appCaches: return Theme.accent
        case .pkgCaches: return Theme.purgeableTint
        case .logs: return Theme.chartSecondary
        case .devArtifacts: return Theme.chartTertiary
        case .savedState: return Theme.swapFill
        }
    }

    /// 该域在给定档位下是否参与了目录遍历。
    ///
    /// 这是前端的域归类映射，不是扫描口径的来源：真正决定扫哪些目录的是内核
    /// （`crates/rinse-macos/src/targets.rs`）。这里只复制同一张表，供界面把「未检查」
    /// 与「检查了但没有可清理项」区分开；两边不一致时以内核返回的 `findings` 为准。
    package func participates(in panel: PlanPanel) -> Bool {
        switch self {
        case .appCaches, .logs:
            return true
        case .pkgCaches:
            return panel == .quick || panel == .standard || panel == .heavy
        case .devArtifacts, .savedState:
            return panel == .standard || panel == .heavy
        }
    }

    /// 该域对应的内核目标 ID 集合（用于按需补扫时只遍历该域目录）。
    package var targetIDs: [String] {
        switch self {
        case .appCaches:
            return ["user-caches", "app-support-caches"]
        case .pkgCaches:
            return ["homebrew-cache", "pkg-manager-caches"]
        case .logs:
            return ["user-logs"]
        case .devArtifacts:
            return ["xcode-derived", "xcode-archives", "ios-device-support", "simulator-caches"]
        case .savedState:
            return ["saved-state"]
        }
    }

    /// 就地按需补扫时传给内核的档位：确保该域下所有目标（含强力洗专属目标）都能参与遍历。
    package var supplementPanelChoice: PanelChoice {
        .heavy
    }

    /// 供扫描进行中页面使用的完整 6 卡片描述列表（前 5 域共享单源 + 第 6 阶段分级选档）。
    static func progressDescriptors() -> [ScanDomainDescriptor] {
        var list = progressOrder.enumerated().map { index, domain in
            ScanDomainDescriptor(
                index: index,
                icon: domain.icon,
                title: domain.title,
                scope: domain.scope,
                isMonospaceScope: true
            )
        }
        list.append(
            ScanDomainDescriptor(
                index: list.count,
                icon: "shield.lefthalf.filled",
                title: "安全分级与选档",
                scope: "体积核算与风险分级",
                isMonospaceScope: false
            )
        )
        return list
    }

    /// 按目标 ID 前缀、路径与类型把单条发现准确归入对应域。
    package static func classify(_ finding: Finding, home: String) -> ScanResultCategory {
        if let targetID = targetIdentifier(fromFindingID: finding.id) {
            return classifyByTarget(targetID, path: finding.path, kind: finding.kind, home: home)
        }
        return classifyFallback(path: finding.path, kind: finding.kind, home: home)
    }

    /// 内核目标 ID 前缀清单：命中后即可按目标语义直接归域，不必回落到路径/类型猜测。
    ///
    /// 与 ``domainPathRules`` 同属前端域归类映射；新增内核目标时两处需一并补齐，
    /// 未识别的目标会自动走 ``classifyFallback(path:kind:home:)`` 稳定归入 `.other`。
    private static let knownTargetIDs = [
        "app-support-caches",
        "pkg-manager-caches",
        "ios-device-support",
        "simulator-caches",
        "homebrew-cache",
        "xcode-archives",
        "xcode-derived",
        "user-caches",
        "saved-state",
        "user-logs",
        "trash",
    ]

    private static func targetIdentifier(fromFindingID id: String) -> String? {
        for targetID in knownTargetIDs where id.hasPrefix("\(targetID)-") {
            return targetID
        }
        return nil
    }

    private static func classifyByTarget(
        _ targetID: String,
        path: String,
        kind: EntryKind,
        home: String
    ) -> ScanResultCategory {
        switch targetID {
        case "homebrew-cache", "pkg-manager-caches":
            return .domain(.pkgCaches)
        case "user-caches", "app-support-caches":
            return .domain(isPackageManagerPath(path, home: home) ? .pkgCaches : .appCaches)
        case "user-logs":
            return .domain(.logs)
        case "xcode-derived", "xcode-archives", "ios-device-support", "simulator-caches":
            return .domain(.devArtifacts)
        case "saved-state":
            return .domain(.savedState)
        default:
            return classifyFallback(path: path, kind: kind, home: home)
        }
    }

    private static func classifyFallback(
        path: String,
        kind: EntryKind,
        home: String
    ) -> ScanResultCategory {
        switch kind {
        case .cache:
            return .domain(isPackageManagerPath(path, home: home) ? .pkgCaches : .appCaches)
        case .log:
            return .domain(.logs)
        case .derivedData, .archive, .deviceSupport:
            return .domain(.devArtifacts)
        case .savedState:
            return .domain(.savedState)
        case .trash, .largeFile, .uninstallResidue, .other, .unknown:
            return .other
        }
    }

    /// 按绝对路径直接归类所属扫描域（供跳过条目兜底归类与嵌套包管理器识别共用）。
    package static func classifyPath(_ path: String, home: String) -> ScanResultCategory {
        let normalizedHome = home.hasSuffix("/") ? String(home.dropLast()) : home
        for rule in domainPathRules {
            let prefix = normalizedHome + rule.suffix
            if path == prefix || path.hasPrefix(prefix + "/") {
                return .domain(rule.domain)
            }
        }
        return .other
    }

    /// 首页目录相对 `home` 的路径前缀 → 域，按「具体在前、笼统在后」排列。
    ///
    /// 顺序有意义：`~/Library/Caches/pnpm` 必须比 `~/Library/Caches` 先命中，
    /// 否则嵌套的包管理器缓存会被吞进应用缓存。`classifyPath` 单向扫描，命中即返回。
    private static let domainPathRules: [(suffix: String, domain: ScanDomain)] = [
        ("/Library/Caches/Homebrew", .pkgCaches),
        ("/Library/Caches/pnpm", .pkgCaches),
        ("/Library/pnpm", .pkgCaches),
        ("/.npm", .pkgCaches),
        ("/.cargo", .pkgCaches),
        ("/Library/Caches", .appCaches),
        ("/Library/Logs", .logs),
        ("/Library/Developer/Xcode/DerivedData", .devArtifacts),
        ("/Library/Developer/Xcode/Archives", .devArtifacts),
        ("/Library/Developer/Xcode/iOS DeviceSupport", .devArtifacts),
        ("/Library/Developer/CoreSimulator/Caches", .devArtifacts),
        ("/Library/Saved Application State", .savedState),
    ]

    /// 识别嵌套在 `~/Library/Caches` 或用户主目录下的包管理器缓存（避免因嵌套去重回落到普通缓存）。
    private static func isPackageManagerPath(_ path: String, home: String) -> Bool {
        classifyPath(path, home: home) == .domain(.pkgCaches)
    }
}

/// 结果页左栏分类节点：核心 5 大扫描域 + 兼容外部/扩展项的「其他项目」兜底类目。
package enum ScanResultCategory: Hashable, Identifiable, Sendable {
    case domain(ScanDomain)
    case other

    package var id: String {
        switch self {
        case .domain(let domain): return domain.id
        case .other: return "other"
        }
    }

    package var title: String {
        switch self {
        case .domain(let domain): return domain.title
        case .other: return "其他项目"
        }
    }

    package var shortLabel: String {
        switch self {
        case .domain(let domain): return domain.shortLabel
        case .other: return "其他"
        }
    }

    package var icon: String {
        switch self {
        case .domain(let domain): return domain.icon
        case .other: return "tray"
        }
    }

    package var scope: String {
        switch self {
        case .domain(let domain): return domain.scope
        case .other: return "扩展与附加发现项"
        }
    }

    var color: Color {
        switch self {
        case .domain(let domain): return domain.color
        case .other: return Theme.chartCache
        }
    }

    package func participates(in panel: PlanPanel) -> Bool {
        switch self {
        case .domain(let domain): return domain.participates(in: panel)
        case .other: return true
        }
    }
}

/// 单个域在当前视角下的字节与条数统计（供构成条与左侧导览共同消费）。
package struct ScanDomainSummary: Identifiable, Equatable, Sendable {
    package let category: ScanResultCategory
    package let bytes: UInt64
    package let count: Int
    package let share: Double
    package let isIncludedInScan: Bool

    package var id: String { category.id }
}
