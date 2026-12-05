import Testing

@testable import RinseContract
@testable import RinseUI

/// 未移出明细的展示模型：路径一列、短标签一列，标签只来自结构化字段。
@Suite struct ApplyProblemRowsTests {
    private func skipped(
        _ path: String = "/Users/alice/Library/Caches/Google",
        code: ApplySkipCode? = .inUse,
        processes: [String] = [],
        reason: String? = nil
    ) -> ApplyOutcome {
        ApplyOutcome(
            findingID: "id-\(path)",
            path: path,
            status: .skipped,
            bytes: 1,
            trashedPath: nil,
            reason: reason ?? "逐条原因",
            skipCode: code,
            blockingProcesses: processes
        )
    }

    /// 被占用时右栏就是进程名，多个进程用顿号连接；悬停提示保留完整原因。
    @Test func inUseRowsUseProcessNamesAsLabels() {
        let report = ApplyReport.fixture(
            skippedCount: 2,
            outcomes: [
                skipped("/a", processes: ["Chrome", "node"]),
                skipped("/b", processes: ["Raycast"]),
            ]
        )

        let rows = ApplyProblemRow.rows(for: report)
        #expect(rows.map(\.path) == ["/a", "/b"])
        #expect(rows.map(\.label) == ["Chrome、node", "Raycast"])
        #expect(rows.map(\.isBlocking) == [true, true])
        #expect(rows[0].detail == "逐条原因")
    }

    /// 认得出被占用但拿不到名单时，仍给出可读短语，而不是整句文案。
    @Test func inUseWithoutNamesStillReadsAsInUse() {
        let report = ApplyReport.fixture(skippedCount: 1, outcomes: [skipped(code: .inUse)])
        let row = ApplyProblemRow.rows(for: report)[0]
        #expect(row.label == "正在使用")
        #expect(row.isBlocking == false)
    }

    /// 每个跳过码都有确定短语；未知码与旧内核的缺失值落回「其他原因」。
    @Test func everySkipCodeHasAShortLabel() {
        let codes: [ApplySkipCode?] = [
            .inUse,
            .missing,
            .symlink,
            .crossDevice,
            .outOfScope,
            .riskDenied,
            .duplicateOrNested,
            .probeFailed,
            .unknown,
            nil,
        ]
        let report = ApplyReport.fixture(
            skippedCount: UInt64(codes.count),
            outcomes: codes.enumerated().map { index, code in
                skipped("/p\(index)", code: code)
            }
        )

        let labels = ApplyProblemRow.rows(for: report).map(\.label)
        #expect(
            labels == [
                "正在使用",
                "已不存在",
                "符号链接",
                "其他卷",
                "越出允许域",
                "风险不允许",
                "批次内重复",
                "无法确认占用",
                "其他原因",
                "其他原因",
            ])
    }

    /// 系统失败没有跳过码：右栏说「系统拒绝」，不与安全跳过混为一谈。
    @Test func failedOutcomeWithoutCodeReadsAsSystemRejection() {
        let failed = ApplyOutcome(
            findingID: "id-failed",
            path: "/c",
            status: .failed,
            bytes: 1,
            trashedPath: nil,
            reason: "无法移入废纸篓：权限不足",
            skipCode: nil,
            blockingProcesses: []
        )
        let report = ApplyReport.fixture(
            skippedCount: 0,
            failedCount: 1,
            outcomes: [failed]
        )

        let row = ApplyProblemRow.rows(for: report)[0]
        #expect(row.label == "系统拒绝")
        #expect(row.detail == "无法移入废纸篓：权限不足")
    }

    /// 撤销结果没有结构化跳过码，统一短标签，原因放悬停提示。
    @Test func rollbackRowsUseSingleShortLabel() {
        let rollback = RollbackReport.fixture(
            restoredCount: 0,
            skippedCount: 1,
            outcomes: [
                RollbackOutcome(
                    findingID: "id-a",
                    path: "/Users/alice/Library/Caches/Google",
                    trashedPath: "/Users/alice/.Trash/Google",
                    status: .skipped,
                    reason: "原路径已被重新创建，未覆盖"
                )
            ]
        )

        let rows = ApplyProblemRow.rows(for: rollback)
        #expect(rows.count == 1)
        #expect(rows[0].label == "未能恢复")
        #expect(rows[0].detail == "原路径已被重新创建，未覆盖")
        #expect(rows[0].isBlocking == false)
    }

    /// 成功移出的条目不进明细；同一路径重复出现时 id 仍唯一。
    @Test func trashedRowsAreExcludedAndIDsStayUnique() {
        let trashed = ApplyOutcome(
            findingID: "id-done",
            path: "/done",
            status: .trashed,
            bytes: 1,
            trashedPath: "/Users/alice/.Trash/done",
            reason: nil,
            skipCode: nil,
            blockingProcesses: []
        )
        let report = ApplyReport.fixture(
            trashedCount: 1,
            skippedCount: 2,
            outcomes: [trashed, skipped("/dup"), skipped("/dup")]
        )

        let rows = ApplyProblemRow.rows(for: report)
        #expect(rows.count == 2)
        #expect(Set(rows.map(\.id)).count == 2)
    }
}
