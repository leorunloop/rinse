import Foundation
import RinseContract
import Testing

@testable import RinseBridge

/// 经由真实的 C ABI 调用链接进来的 Rust 库：守住指针的交接，以及两边对载荷的理解是同一份。
///
/// 扫描只对着临时目录里搭出来的假 home，不碰真实用户目录。
@Suite struct RustEngineTests {
    private let engine = RustEngine()

    /// 一个临时的假 home；`body` 结束后整个目录一并删除。
    private func withFixtureHome<Value>(_ body: (URL) async throws -> Value) async throws -> Value {
        let home = FileManager.default.temporaryDirectory
            .appendingPathComponent("rinse-bridge-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        return try await body(home)
    }

    private func writeFile(at url: URL, byteCount: Int) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data(repeating: 0x78, count: byteCount).write(to: url)
    }

    @Test func theLinkedLibrarySpeaksTheABIThisAppWasBuiltAgainst() throws {
        try engine.checkCompatibility()
    }

    @Test func statusIsAnInstantReadingWithoutCPU() async throws {
        let report = try await engine.status()

        #expect(report.home.hasPrefix("/"), "home 必须是绝对路径：\(report.home)")
        #expect(report.cpu == nil, "瞬时读数不能带 CPU")
        #expect(report.disk.totalBytes > 0)
        #expect(report.disk.importantAvailableBytes >= report.disk.availableBytes)
        #expect(report.memory.totalBytes > 0)
    }

    @Test func sampleReturnsTheSameReadingsAsStatus() async throws {
        let sampled = try await engine.sample()
        let instant = try await engine.status()

        #expect(sampled.home == instant.home)
        #expect(sampled.disk.totalBytes == instant.disk.totalBytes)
        #expect(sampled.memory.totalBytes == instant.memory.totalBytes)
    }

    @Test func scanFindsWhatIsInTheFixtureHomeAndNothingOutsideIt() async throws {
        try await withFixtureHome { home in
            let megabyte = 1_048_576
            try writeFile(at: home.appendingPathComponent("Library/Caches/big/blob.bin"), byteCount: 2 * megabyte)
            try writeFile(at: home.appendingPathComponent("Library/Caches/small/tiny.bin"), byteCount: 1024)

            let plan = try await engine.scan(ScanRequest(home: home.path, panel: .quick))

            let big = try #require(plan.findings.first { $0.path.hasSuffix("/Library/Caches/big") })
            #expect(big.kind == .cache)
            #expect(big.risk == .safe)
            #expect(big.bytes == UInt64(2 * megabyte))
            #expect(plan.selected.map(\.findingID) == [big.id], "只有超过阈值的那一项入选")
            #expect(plan.reclaimableBytes == big.bytes)
            #expect(plan.skipped.count == 1, "小于阈值的那一项要带着原因出现在 skipped 里")
            #expect(plan.findings.allSatisfy { $0.path.hasPrefix(home.path + "/") })
            #expect(plan.scan.walker == .fast)
            #expect(!plan.isLowerBound)
        }
    }

    @Test func automaticPanelChoiceIsAccepted() async throws {
        try await withFixtureHome { home in
            let plan = try await engine.scan(ScanRequest(home: home.path, panel: .auto))

            #expect(plan.findings.isEmpty)
            #expect(!plan.dispatch.reasons.isEmpty, "自动选档必须说明理由")
        }
    }

    @Test func aRejectedRequestSurfacesAsNoResponseFromThatFunction() async {
        // 扫描根不是绝对路径：内核拒绝执行，C 函数返回空指针。
        await #expect(throws: BridgeError.noResponse(function: "rinse_scan_json")) {
            _ = try await engine.scan(ScanRequest(home: "relative/path", panel: .quick))
        }
    }

    @Test func bridgeErrorsExplainThemselves() {
        #expect(
            BridgeError.incompatibleABI(linked: 1, expected: 2).localizedDescription
                == "链接的 Rust 库 ABI 版本是 1，本 App 需要 2，请重新构建"
        )
        #expect(BridgeError.noResponse(function: "rinse_scan_json").localizedDescription.contains("rinse_scan_json"))
    }
    @Test func listAppsDecodesTheBareArrayPayload() async throws {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let apps = try await engine.listInstalledApps(home: home)
        #expect(apps.allSatisfy { !$0.bundleID.isEmpty && $0.path.hasSuffix(".app") })
    }

}
