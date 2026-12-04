import RinseContract
import Testing

@testable import RinseUI

/// 构造一条结果：测试只关心跳过码与进程名单，其余字段保持平常取值。
private func outcome(
    _ path: String = "/Users/alice/Library/Caches/Google",
    status: ApplyStatus = .skipped,
    reason: String? = nil,
    skipCode: ApplySkipCode? = nil,
    blockingProcesses: [String] = []
) -> ApplyOutcome {
    ApplyOutcome(
        findingID: "id-\(path)",
        path: path,
        status: status,
        bytes: 1,
        trashedPath: nil,
        reason: reason,
        skipCode: skipCode,
        blockingProcesses: blockingProcesses
    )
}

/// 跳过原因的归类和话术：用户点完清理最想知道的「为什么没清掉」。
@Suite struct ApplySkipDigestTests {
    /// 内核逐条给出跳过码与进程名；界面要聚合成一句能照着做的话。
    @Test func groupsInUseOutcomesAndDedupesProcessNames() throws {
        let digest = ApplySkipDigest.digest(of: [
            outcome(skipCode: .inUse, blockingProcesses: ["ChatGPT", "Codex (Aperitif)"]),
            outcome(skipCode: .inUse, blockingProcesses: ["Raycast", "node"]),
            outcome(skipCode: .inUse, blockingProcesses: ["Antigravity"]),
        ])

        #expect(digest.count == 1)
        let category = try #require(digest.first)
        // 三个条目里提到了 5 个不同进程：ChatGPT、Codex、Raycast、node、Antigravity。
        #expect(category.headline == "5 个应用正在写这些目录")
        // 进程名要能取出来、去重、排序，供界面直接展示。
        #expect(category.affected == ["Antigravity", "ChatGPT", "Codex (Aperitif)", "Raycast", "node"])
        #expect(category.advice.contains("退出"))
        // count 是「被占用的条目数」，不是进程数。
        #expect(category.count == 3)
    }

    /// 内核只给出 `in_use` 但取不到名单时，仍然归到这一类。
    @Test func handlesInUseCodeWithoutProcessNames() {
        let digest = ApplySkipDigest.digest(of: [outcome(skipCode: .inUse)])
        #expect(digest.count == 1)
        #expect(digest.first?.affected.isEmpty == true)
        #expect(digest.first?.headline == "1 项正被应用写入")
    }

    /// 同一类跳过码只出一条，条目数正确合并。
    @Test func mergesSameCodeIntoOneCategory() {
        let digest = ApplySkipDigest.digest(of: [
            outcome(skipCode: .missing),
            outcome(skipCode: .missing),
        ])
        #expect(digest.count == 1)
        #expect(digest.first?.headline == "2 项在扫描后已经不存在")
    }

    /// 不同跳过码要分开归类，不能混成一句「其他原因」。
    @Test func separatesDistinctSkipCodes() {
        let digest = ApplySkipDigest.digest(of: [
            outcome(skipCode: .inUse, blockingProcesses: ["Chrome"]),
            outcome(skipCode: .missing),
            outcome(skipCode: .symlink),
            outcome(reason: "某种全新原因"),
        ])

        #expect(digest.count == 4)
        #expect(digest.map(\.id) == ["in-use", "vanished", "symlink", "other"])
    }

    /// 每个跳过码都有确定归属：三类各有栏目，其余与旧内核的缺失值统一落「其他」。
    @Test func classifiesEveryDocumentedSkipCode() throws {
        let digest = ApplySkipDigest.digest(of: [
            outcome(skipCode: .inUse, blockingProcesses: ["Chrome"]),
            outcome(skipCode: .missing),
            outcome(skipCode: .symlink),
            outcome(skipCode: .crossDevice),
            outcome(skipCode: .outOfScope),
            outcome(skipCode: .riskDenied),
            outcome(skipCode: .duplicateOrNested),
            outcome(skipCode: .probeFailed),
            outcome(skipCode: .unknown),
            outcome(skipCode: nil),
        ])

        #expect(digest.map(\.id) == ["in-use", "vanished", "symlink", "other"])
        #expect(digest.map(\.count) == [1, 1, 1, 7])
    }

    /// 进程名单自身带重复或乱序时，展示前仍要收口成去重且排序的样子。
    @Test func sortsAndDedupesProcessNames() throws {
        let digest = ApplySkipDigest.digest(of: [
            outcome(skipCode: .inUse, blockingProcesses: ["node", "Chrome", "node"])
        ])

        let category = try #require(digest.first)
        #expect(category.affected == ["Chrome", "node"])
        #expect(category.headline == "2 个应用正在写这些目录")
    }

    /// 成功移出的条目不参与跳过统计，哪怕它意外带了跳过码。
    @Test func ignoresTrashedOutcomes() {
        let digest = ApplySkipDigest.digest(of: [
            outcome(status: .trashed, skipCode: .inUse, blockingProcesses: ["Chrome"]),
            outcome(skipCode: .missing),
        ])
        #expect(digest.count == 1)
        #expect(digest.first?.id == "vanished")
    }

    /// 全部成功时不该产出任何提示。
    @Test func emptyWhenNothingSkipped() {
        #expect(ApplySkipDigest.digest(of: []).isEmpty)
        #expect(ApplySkipDigest.digest(of: [outcome(status: .trashed)]).isEmpty)
    }
}
