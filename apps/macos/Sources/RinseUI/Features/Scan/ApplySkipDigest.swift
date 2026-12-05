import Foundation
import RinseContract

/// 把内核返回的结构化跳过码聚合成一句用户能照着行动的话。
///
/// 为什么需要这一层：内核逐条给出「为什么没清掉」，界面上直接铺开三条同样的句子，
/// 用户读到的是一堆设备细节；而把同类原因聚合后，用户看到的是一句「先退出这几个应用」。
///
/// 归类只认 `ApplyOutcome.skipCode`，不解析 `reason` 的中文文案：
/// 文案是给人看的，措辞随时可以改，归类和计数不该跟着变。
/// 没有跳过码（旧内核、系统失败）或遇到不认识的取值时，安全落入「其他原因」。
enum ApplySkipDigest {
    /// 聚合原因的强类型分类，供界面按枚举分支展示标题与建议，不依赖字符串字面量。
    enum Kind: String, Equatable, Sendable {
        case inUse = "in-use"
        case vanished
        case symlink
        case other
    }

    /// 一类原因：一句话说明 + 涉及的条目数，可附带需要用户处理的对象（进程名/路径）。
    struct Category: Identifiable, Equatable {
        let kind: Kind
        /// 「3 项正在被应用写入」这样的短语。
        let headline: String
        /// 需要用户先处理的对象，比如 `ChatGPT、Raycast`。
        let affected: [String]
        /// 建议的下一步。
        let advice: String
        let count: Int

        var id: String { kind.rawValue }
    }

    /// 从一次清理的结果里归纳出可以照着做的一句话。
    ///
    /// 返回空数组表示没有跳过/失败项——调用方据此决定要不要显示这段。
    static func digest(of outcomes: [ApplyOutcome]) -> [Category] {
        let problems = outcomes.filter { $0.status != .trashed }
        guard !problems.isEmpty else { return [] }

        var inUseItems = 0
        var inUseNames: [String] = []
        var missing = 0
        var symlink = 0
        var other = 0

        for outcome in problems {
            switch outcome.skipCode {
            case .inUse:
                inUseItems += 1
                // 内核已经排序去重；这里再收口一次，避免不同内核版本给出的名单有重复。
                for name in outcome.blockingProcesses where !inUseNames.contains(name) {
                    inUseNames.append(name)
                }
            case .missing:
                missing += 1
            case .symlink:
                symlink += 1
            case .crossDevice, .outOfScope, .riskDenied, .duplicateOrNested, .probeFailed, .unknown, nil:
                other += 1
            }
        }

        var categories: [Category] = []
        // 注意判据是「有被占用的条目」，不是「进程名非空」：
        // 内核可能取不到名单，那时仍要归到这一类，只是没有可展示的应用名。
        if inUseItems > 0 {
            let headline =
                inUseNames.isEmpty
                ? "\(inUseItems) 项正被应用写入"
                : "\(inUseNames.count) 个应用正在写这些目录"
            categories.append(
                Category(
                    kind: .inUse,
                    headline: headline,
                    affected: inUseNames.sorted(),
                    advice: "退出上述应用后重试即可清理；应用运行时日志在持续写入，此时移走可能让它出错。",
                    count: inUseItems
                )
            )
        }
        if missing > 0 {
            categories.append(
                Category(
                    kind: .vanished,
                    headline: "\(missing) 项在扫描后已经不存在",
                    affected: [],
                    advice: "多半是应用自己清理了，无需处理。",
                    count: missing
                )
            )
        }
        if symlink > 0 {
            categories.append(
                Category(
                    kind: .symlink,
                    headline: "\(symlink) 项已变成符号链接",
                    affected: [],
                    advice: "为安全起见不跟随链接，可跳过。",
                    count: symlink
                )
            )
        }
        if other > 0 {
            categories.append(
                Category(
                    kind: .other,
                    headline: "\(other) 项因其他原因未移出",
                    affected: [],
                    advice: "展开明细可以看到每一项的具体原因。",
                    count: other
                )
            )
        }
        return categories
    }
}
