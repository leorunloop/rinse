import RinseContract

/// 未移出/未恢复条目的展示模型：一行一条，路径 + 短标签 + 悬停用的完整原因。
///
/// 标签只来自结构化字段（`skipCode` / `blockingProcesses`），不解析中文文案：
/// 一行里重复二十遍「有进程正在使用（…），请先退出后重试」正是上一版难读的根源。
struct ApplyProblemRow: Identifiable, Equatable {
    /// 稳定身份：原始顺序 + 路径。同一路径在批次里重复出现时也不会撞。
    let id: String
    /// 原路径。
    let path: String
    /// 右栏短标签：占用应用名，或跳过码对应的短语。
    let label: String
    /// 完整原因，供悬停提示与无障碍朗读。
    let detail: String
    /// 是否因被占用而跳过：右栏用警示色强调，其余用三级文字色。
    let isBlocking: Bool

    /// 清理结果里的未移出项，保持内核返回的顺序。
    static func rows(for report: ApplyReport) -> [ApplyProblemRow] {
        report.problemOutcomes.enumerated().map { index, outcome in
            ApplyProblemRow(
                id: "\(index)-\(outcome.path)",
                path: outcome.path,
                label: label(for: outcome),
                detail: outcome.reason ?? "未移出",
                isBlocking: !outcome.blockingProcesses.isEmpty
            )
        }
    }

    /// 撤销结果里的未恢复项。
    ///
    /// 回滚结果没有结构化跳过码，统一用「未能恢复」作短标签，具体原因放悬停提示。
    static func rows(for rollback: RollbackReport) -> [ApplyProblemRow] {
        rollback.problemOutcomes.enumerated().map { index, outcome in
            ApplyProblemRow(
                id: "\(index)-\(outcome.path)",
                path: outcome.path,
                label: "未能恢复",
                detail: outcome.reason ?? "未能恢复",
                isBlocking: false
            )
        }
    }

    /// 右栏短标签：优先列出占用进程，其次退回跳过码的短语。
    private static func label(for outcome: ApplyOutcome) -> String {
        if !outcome.blockingProcesses.isEmpty {
            return outcome.blockingProcesses.joined(separator: "、")
        }
        switch outcome.skipCode {
        case .inUse: return "正在使用"
        case .missing: return "已不存在"
        case .symlink: return "符号链接"
        case .crossDevice: return "其他卷"
        case .outOfScope: return "越出允许域"
        case .riskDenied: return "风险不允许"
        case .duplicateOrNested: return "批次内重复"
        case .probeFailed: return "无法确认占用"
        case .unknown, nil:
            return outcome.status == .failed ? "系统拒绝" : "其他原因"
        }
    }
}
