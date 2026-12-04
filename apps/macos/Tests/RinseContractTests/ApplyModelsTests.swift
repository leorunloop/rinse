import Foundation
import Testing

@testable import RinseContract

/// 清理结果的结构化跳过字段：新载荷能分类，旧载荷能解码，未知取值不炸。
@Suite struct ApplyModelsTests {
    private func decodeOutcome(_ outcomeJSON: String) throws -> ApplyOutcome {
        let report = """
            {
              "schema_version": 2,
              "batch_id": "batch-1796290805",
              "journal_path": "/Users/alice/Library/Application Support/Rinse/journals/batch-1796290805.json",
              "completed_at_unix": 1796290805,
              "trashed_count": 0,
              "trashed_bytes": 0,
              "skipped_count": 1,
              "failed_count": 0,
              "outcomes": [\(outcomeJSON)]
            }
            """
        return try ContractCodec.decode(ApplyReport.self, from: Data(report.utf8)).outcomes[0]
    }

    /// 旧内核不写 `skip_code` / `blocking_processes`：解码成 `nil` 与空数组。
    @Test func legacyOutcomeDecodesWithoutStructuredFields() throws {
        let outcome = try decodeOutcome(
            """
            {
              "finding_id": "user-caches-a",
              "path": "/Users/alice/Library/Caches/Google",
              "status": "skipped",
              "bytes": 100,
              "trashed_path": null,
              "reason": "目标已不存在或无法读取"
            }
            """
        )

        #expect(outcome.skipCode == nil)
        #expect(outcome.blockingProcesses.isEmpty)
    }

    /// 新内核的跳过码与进程名要原样解出来，供界面直接聚合。
    @Test func structuredOutcomeDecodesSkipCodeAndProcesses() throws {
        let outcome = try decodeOutcome(
            """
            {
              "finding_id": "user-caches-a",
              "path": "/Users/alice/Library/Caches/Google",
              "status": "skipped",
              "bytes": 100,
              "trashed_path": null,
              "reason": "有进程正在使用（Google Chrome），请先退出后重试",
              "skip_code": "in_use",
              "blocking_processes": ["Google Chrome"]
            }
            """
        )

        #expect(outcome.skipCode == .inUse)
        #expect(outcome.blockingProcesses == ["Google Chrome"])
    }

    /// 内核新增了本 App 不认识的跳过码：落回 `unknown`，载荷其余部分照常可用。
    @Test func unrecognizedSkipCodeFallsBackToUnknown() throws {
        let outcome = try decodeOutcome(
            """
            {
              "finding_id": "user-caches-a",
              "path": "/Users/alice/Library/Caches/Google",
              "status": "skipped",
              "bytes": 100,
              "trashed_path": null,
              "reason": "某种全新原因",
              "skip_code": "some_future_code"
            }
            """
        )

        #expect(outcome.skipCode == .unknown)
        #expect(outcome.blockingProcesses.isEmpty)
    }

    /// 所有文档化的跳过码都能按内核的写法解出来。
    @Test func everyDocumentedSkipCodeDecodes() {
        let pairs: [(String, ApplySkipCode)] = [
            ("in_use", .inUse),
            ("missing", .missing),
            ("symlink", .symlink),
            ("cross_device", .crossDevice),
            ("out_of_scope", .outOfScope),
            ("risk_denied", .riskDenied),
            ("duplicate_or_nested", .duplicateOrNested),
            ("probe_failed", .probeFailed),
        ]
        for (raw, expected) in pairs {
            #expect(ApplySkipCode(rawValue: raw) == expected)
        }
    }
}
