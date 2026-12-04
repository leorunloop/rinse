import SwiftUI

/// 每个扫描域「是什么、删了会怎样」的说明，以及它是否适合默认勾选。
///
/// 为什么单独成文件：`ScanDomain` 已经有归类职责（297 行），说明文案与安全分档
/// 是另一件事——它们要说给用户听，措辞会反复打磨，且与归类逻辑无关。
///
/// 分档的依据是**用户的实际代价**，不是内核的 `Risk` 两档：
/// 内核只区分「可重建 / 会丢状态」，但对用户来说「浏览器缓存删了无感」与
/// 「go-build 删了要重新编译五分钟」是两件完全不同的事，都叫 Safe 会误导人。
extension ScanDomain {
    /// 默认勾选档位：只有这一档会在扫描完成后自动打勾。
    ///
    /// 界面上这一档的共同点是「删了不影响你正在做的事」：应用会自己重建，
    /// 或者本来就是要定期清的日志。开发相关的一律不进这一档。
    var isRecommendedByDefault: Bool {
        switch self {
        case .appCaches, .logs:
            return true
        case .pkgCaches, .devArtifacts, .savedState:
            return false
        }
    }

    /// 这一域是否与开发工作强相关（用于文案里区分「日常用户」与「开发者」）。
    var isDeveloperRelated: Bool {
        switch self {
        case .devArtifacts:
            return true
        case .appCaches, .pkgCaches, .logs, .savedState:
            return false
        }
    }

    /// 一句话说清这是什么。
    var impactSummary: String {
        switch self {
        case .appCaches:
            return "应用运行时生成的临时文件，应用会自己重建"
        case .pkgCaches:
            return "包管理器下载过的依赖包副本"
        case .logs:
            return "应用与系统的运行日志、崩溃报告"
        case .devArtifacts:
            return "编译中间产物、构建索引与归档"
        case .savedState:
            return "应用为「重新打开上次窗口」保存的状态"
        }
    }

    /// 删掉之后具体会发生什么。
    ///
    /// 这一段是这次改动的核心：用户在这之前只能看到一个「安全」徽章，
    /// 却不知道 Safe 内部也有代价差别。文案里必须写清代价，而不是只说「可重建」。
    var impactDetail: String {
        switch self {
        case .appCaches:
            return "应用下次启动会重新生成，只是首次打开稍慢一点。不影响登录状态、设置与数据。"
        case .pkgCaches:
            return "下次安装依赖时要重新下载，离线环境下会装不上。已装好的项目不受影响。"
        case .logs:
            return "日志是排查问题的凭据，删掉后历史上的崩溃记录就无法追溯了。系统与应用会继续写新的。"
        case .devArtifacts:
            return "下次编译会从头重建，首次编译明显变慢。归档与符号文件删掉后，已发布版本的崩溃报告将无法还原。"
        case .savedState:
            return "下次启动应用时不会恢复上次的窗口与标签页，应用本身与数据不受影响。"
        }
    }

    /// 这一类里混着「日常无感」与「开发有代价」的子项时的额外提醒。
    ///
    /// 典型例子：`~/Library/Caches` 下既有浏览器缓存，也有 `go-build`、
    /// `ms-playwright` 这类删了要付开发代价的目录。
    var developerCaveat: String? {
        guard self == .appCaches else { return nil }
        return "`go-build`、`Codex`、`ms-playwright` 等开发工具链目录删掉后要重新编译或重新安装，"
            + "它们已被单独标为谨慎项，默认不勾选；这里默认勾上的只有应用自己会重建的那部分。"
    }
}

extension ScanResultCategory {
    /// 供界面直接使用的说明组合；「其他项目」没有固定语义，给出兜底文案。
    var impactSummary: String {
        switch self {
        case .domain(let domain): return domain.impactSummary
        case .other: return "不属于上述五类的其他候选项"
        }
    }

    var impactDetail: String {
        switch self {
        case .domain(let domain): return domain.impactDetail
        case .other: return "类型混杂，建议逐条确认路径后再决定是否清理。"
        }
    }

    var developerCaveat: String? {
        switch self {
        case .domain(let domain): return domain.developerCaveat
        case .other: return nil
        }
    }

    var isRecommendedByDefault: Bool {
        switch self {
        case .domain(let domain): return domain.isRecommendedByDefault
        case .other: return false
        }
    }
}
