import Foundation
import Testing

@testable import RinseContract
@testable import RinseUI

/// 跨次扫描增量对账与单域补扫合并的纯逻辑测试。
@Suite struct ScanDeltaAndMergeTests {
    private static let home = "/Users/alice"

    private func makeTempStoreURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("rinse-delta-test-\(UUID().uuidString).json")
    }

    private func makeFinding(
        id: String,
        path: String,
        kind: EntryKind = .cache,
        bytes: UInt64,
        risk: Risk = .safe
    ) -> Finding {
        Finding(
            id: id,
            path: path,
            kind: kind,
            bytes: bytes,
            risk: risk,
            ageDays: 2,
            note: "测试项"
        )
    }

    @Test func firstScanEstablishesBaselineWithoutDeltas() {
        let storeURL = makeTempStoreURL()
        defer { try? FileManager.default.removeItem(at: storeURL) }

        let scan = CompletedScan(
            home: Self.home,
            plan: .fixture(
                generatedAtUnix: 1_000,
                findings: [
                    makeFinding(id: "user-caches-a", path: "\(Self.home)/Library/Caches/A", bytes: 100_000_000)
                ]
            )
        )

        #expect(ScanDeltaStore.reconcile(scan: scan, storeURL: storeURL) == nil)
    }

    @Test func secondScanDetectsAbsoluteRelativeGrowthAndAddedItems() throws {
        let storeURL = makeTempStoreURL()
        defer { try? FileManager.default.removeItem(at: storeURL) }

        let pathA = "\(Self.home)/Library/Caches/Google"
        let pathB = "\(Self.home)/Library/Caches/SmallRelative"
        let pathC = "\(Self.home)/Library/Caches/Noise"
        let pathNew = "\(Self.home)/Library/Caches/NewLarge"

        let first = CompletedScan(
            home: Self.home,
            plan: .fixture(
                generatedAtUnix: 1_000,
                findings: [
                    makeFinding(id: "user-caches-a", path: pathA, bytes: 1_000_000_000),
                    makeFinding(id: "user-caches-b", path: pathB, bytes: 100_000_000),
                    makeFinding(id: "user-caches-c", path: pathC, bytes: 100_000_000),
                ]
            )
        )
        _ = ScanDeltaStore.reconcile(scan: first, storeURL: storeURL)

        let second = CompletedScan(
            home: Self.home,
            plan: .fixture(
                generatedAtUnix: 2_000,
                findings: [
                    // 绝对增长 250 MB（>= 200 MB），即便比例 < 30% 也应命中。
                    makeFinding(id: "user-caches-a", path: pathA, bytes: 1_250_000_000),
                    // 相对增长 60 MB（>= 50 MB 且 +60% >= 30%），应命中。
                    makeFinding(id: "user-caches-b", path: pathB, bytes: 160_000_000),
                    // 小幅增长 10 MB，不应产生噪音标签。
                    makeFinding(id: "user-caches-c", path: pathC, bytes: 110_000_000),
                    // 新增项 80 MB（>= 50 MB），应标记为新增。
                    makeFinding(id: "user-caches-new", path: pathNew, bytes: 80_000_000),
                ]
            )
        )

        let snapshot = try #require(ScanDeltaStore.reconcile(scan: second, storeURL: storeURL))
        #expect(snapshot.previousGeneratedAtUnix == 1_000)
        #expect(snapshot.deltasByFindingID["user-caches-a"] == .grew(deltaBytes: 250_000_000))
        #expect(snapshot.deltasByFindingID["user-caches-b"] == .grew(deltaBytes: 60_000_000))
        #expect(snapshot.deltasByFindingID["user-caches-c"] == nil)
        #expect(snapshot.deltasByFindingID["user-caches-new"] == .added(bytes: 80_000_000))

        // 同一时间戳重复对账必须幂等，不覆盖 previous 基准。
        let repeated = try #require(ScanDeltaStore.reconcile(scan: second, storeURL: storeURL))
        #expect(repeated == snapshot)
    }

    @Test func mergingDomainPreservesOtherDomainsAndUpdatesStats() {
        let cacheFinding = makeFinding(
            id: "user-caches-google",
            path: "\(Self.home)/Library/Caches/Google",
            bytes: 200_000_000
        )
        let baseScan = CompletedScan(
            home: Self.home,
            plan: .fixture(
                panel: .quick,
                generatedAtUnix: 3_000,
                findings: [cacheFinding],
                selectedIDs: [cacheFinding.id],
                reclaimableBytes: 200_000_000,
                scan: .fixture(files: 100, elapsedMs: 500, unreadableDirs: 1)
            )
        )

        let derivedFinding = makeFinding(
            id: "xcode-derived-app",
            path: "\(Self.home)/Library/Developer/Xcode/DerivedData/App",
            kind: .derivedData,
            bytes: 300_000_000
        )
        let supplementPlan = Plan.fixture(
            panel: .heavy,
            generatedAtUnix: 3_050,
            findings: [derivedFinding],
            selectedIDs: [derivedFinding.id],
            reclaimableBytes: 300_000_000,
            scan: .fixture(files: 250, elapsedMs: 400, unreadableDirs: 2)
        )

        let merged = baseScan.merging(domain: .devArtifacts, supplementPlan: supplementPlan)

        #expect(merged.plan.generatedAtUnix == 3_000)
        #expect(merged.includes(.domain(.devArtifacts)))
        #expect(merged.supplementedDomains == [.devArtifacts])
        #expect(merged.plan.findings.map(\.id) == [cacheFinding.id, derivedFinding.id])
        #expect(merged.selectedFindingIDs == [cacheFinding.id, derivedFinding.id])
        #expect(merged.plan.reclaimableBytes == 500_000_000)
        #expect(merged.plan.scan.files == 350)
        #expect(merged.plan.scan.elapsedMs == 900)
        #expect(merged.plan.scan.unreadableDirs == 3)
    }

    @Test func directoryBreakdownAggregatesTopThreeAndRemainder() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("rinse-breakdown-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let sizes: [(String, Int)] = [
            ("alpha.bin", 40_000),
            ("beta.bin", 30_000),
            ("gamma.bin", 20_000),
            ("delta.bin", 6_000),
            ("epsilon.bin", 4_000),
        ]
        for (name, size) in sizes {
            try Data(repeating: 0x5A, count: size).write(to: dir.appendingPathComponent(name))
        }

        let breakdown = try #require(ScanFindingMetadataSampler.directoryBreakdown(at: dir.path))
        #expect(breakdown.totalChildCount == 5)
        #expect(breakdown.segments.count == 4)
        #expect(breakdown.segments[0].name == "alpha.bin")
        #expect(breakdown.segments[1].name == "beta.bin")
        #expect(breakdown.segments[2].name == "gamma.bin")
        #expect(breakdown.segments[3].isRemainder)
        #expect(breakdown.segments[3].name == "其余 2 项")
        #expect(breakdown.segments[0].bytes >= breakdown.segments[1].bytes)
        #expect(breakdown.segments[1].bytes >= breakdown.segments[2].bytes)
        let shareSum = breakdown.segments.reduce(0.0) { $0 + $1.share }
        #expect(abs(shareSum - 1.0) < 0.001)
    }

    @Test func segmentedBarLayoutClampsTinySegmentsWithoutOverflowingTotalWidth() {
        let rects = SegmentedBarLayout.segments(
            shares: [0.99, 0.005, 0.005],
            totalWidth: 200,
            minWidth: 6,
            gap: 3
        )

        #expect(rects.count == 3)
        #expect(rects[1].width == 6)
        #expect(rects[2].width == 6)
        let last = rects[2]
        #expect(abs((last.minX + last.width) - 200) < 0.001)
    }
}
