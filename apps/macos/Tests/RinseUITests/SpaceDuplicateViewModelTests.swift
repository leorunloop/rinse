import Foundation
import Testing

@testable import RinseContract
@testable import RinseUI

@MainActor
@Suite("空间重复文件状态")
struct SpaceDuplicateViewModelTests {
    private let engine = DuplicateMockEngine()

    @Test func selectingDuplicatesStartsOneScanAndReusesCompletedResult() async {
        let model = SpaceViewModel(engine: engine)
        await model.startScan()
        await model.selectMode(.duplicates)
        await waitForDuplicates(model)

        #expect(await engine.startDuplicateCalls == 1)
        #expect(model.duplicateSnapshot?.status == .completed)
        await model.ensureDuplicates()
        #expect(await engine.startDuplicateCalls == 1)
    }

    @Test func lastUnstagedCopyIsLockedUntilOneIsUnchecked() async {
        let model = SpaceViewModel(engine: engine)
        await model.startScan()
        await model.selectMode(.duplicates)
        await waitForDuplicates(model)
        guard let group = model.duplicateSnapshot?.page?.groups.first else {
            Issue.record("缺少重复组")
            return
        }

        model.toggleStage(group.entries[0])
        model.toggleStage(group.entries[1])
        #expect(model.isLockedAsLastDuplicateCopy(group.entries[2], in: group))

        model.toggleStage(group.entries[2])
        #expect(model.stagedEntries.count == 2)
        #expect(model.errorMessage != nil)

        model.toggleStage(group.entries[0])
        #expect(!model.isLockedAsLastDuplicateCopy(group.entries[2], in: group))
    }

    @Test func changingThresholdCancelsAndStartsANewGeneration() async {
        let model = SpaceViewModel(engine: engine)
        await model.startScan()
        await model.selectMode(.duplicates)
        await waitForDuplicates(model)

        await model.selectDuplicateMinBytes(10_000_000)
        await waitForStartCalls(2)
        await waitForDuplicates(model)

        #expect(model.duplicateMinBytes == 10_000_000)
        #expect(await engine.startDuplicateCalls == 2)
        #expect(await engine.cancelDuplicateCalls == 1)
    }

    @Test func duplicateEntriesDriveKeyboardSelectionAcrossGroups() async {
        let model = SpaceViewModel(engine: engine)
        await model.startScan()
        await model.selectMode(.duplicates)
        await waitForDuplicates(model)

        model.moveSelection(by: 1)
        #expect(model.selectedEntry?.id == 1)
        model.moveSelection(by: 1)
        #expect(model.selectedEntry?.id == 2)
    }

    @Test func applyRefreshesThePrunedDuplicatePage() async {
        let model = SpaceViewModel(engine: engine)
        await model.startScan()
        await model.selectMode(.duplicates)
        await waitForDuplicates(model)
        guard let group = model.duplicateSnapshot?.page?.groups.first else {
            Issue.record("缺少重复组")
            return
        }
        model.toggleStage(group.entries[0])
        model.toggleStage(group.entries[1])

        await model.applyStaged()
        await waitForDuplicates(model)

        #expect(await engine.appliedNodeIDs.count == 1)
        #expect(model.duplicateSnapshot?.page?.totalGroups == 0)
        #expect(model.stagedEntries.isEmpty)
    }

    @Test func applyFromDirectoryModeStillRefreshesDuplicatePage() async {
        let model = SpaceViewModel(engine: engine)
        await model.startScan()
        await model.selectMode(.duplicates)
        await waitForDuplicates(model)
        guard let group = model.duplicateSnapshot?.page?.groups.first else {
            Issue.record("缺少重复组")
            return
        }
        model.toggleStage(group.entries[0])
        model.toggleStage(group.entries[1])

        await model.selectMode(.directory)
        await model.applyStaged()

        #expect(await engine.appliedNodeIDs.count == 1)
        #expect(model.duplicateSnapshot?.page?.totalGroups == 0)
    }

    private func waitForStartCalls(_ count: Int) async {
        for _ in 0..<100 {
            if await engine.startDuplicateCalls >= count {
                return
            }
            try? await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("查重启动次数未达到预期")
    }

    private func waitForDuplicates(_ model: SpaceViewModel) async {
        for _ in 0..<100 {
            if model.duplicateSnapshot?.status == .completed {
                return
            }
            try? await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("查重未在预期时间内完成")
    }
}

private actor DuplicateMockEngine: SpaceEngine {
    private(set) var startDuplicateCalls = 0
    private(set) var cancelDuplicateCalls = 0
    private(set) var appliedNodeIDs: [[UInt32]] = []
    private var page: SpaceDuplicatePage

    init() {
        page = Self.duplicatePage()
    }

    func startSpaceScan(scope: SpaceScanScope) async throws -> SpaceScanStartResponse {
        SpaceScanStartResponse(sessionID: "space-duplicates", status: .scanning)
    }

    func pollSpaceScan(sessionId: String) async throws -> SpaceScanSnapshot {
        SpaceScanSnapshot(
            sessionID: sessionId,
            status: .completed,
            progress: SpaceScanProgress(
                dirsScanned: 1,
                filesScanned: 3,
                bytesScanned: 3_000,
                currentPath: "/Users/test",
                elapsedMs: 10,
                inaccessibleDirCount: 0
            ),
            volume: nil,
            rootID: 0,
            totalNodes: 4,
            error: nil
        )
    }

    func cancelSpaceScan(sessionId: String) async throws -> SpaceScanSnapshot {
        try await pollSpaceScan(sessionId: sessionId)
    }

    func listSpaceChildren(
        sessionId: String,
        nodeId: UInt32,
        sort: SpaceSortBy,
        limit: UInt32
    ) async throws -> SpaceChildrenPage {
        SpaceChildrenPage(
            nodeID: nodeId,
            breadcrumbs: [SpaceBreadcrumbItem(id: 0, name: "Home", path: "/Users/test")],
            totalAllocBytes: 3_000,
            totalCount: 0,
            entries: []
        )
    }

    func querySpaceSlice(sessionId: String, query: SpaceSliceQuery) async throws -> SpaceSlicePage {
        SpaceSlicePage(
            kind: query.kind,
            minAllocBytes: query.minAllocBytes ?? 0,
            olderThanDays: query.olderThanDays,
            totalCount: 0,
            totalAllocBytes: 0,
            entries: []
        )
    }

    func freeSpaceSession(sessionId: String) async throws -> SpaceSessionFreeResponse {
        SpaceSessionFreeResponse(released: true)
    }

    func applySpaceNodes(sessionId: String, nodeIds: [UInt32]) async throws -> SpaceApplyReport {
        appliedNodeIDs.append(nodeIds)
        page = SpaceDuplicatePage(
            minBytes: 1_000_000,
            totalGroups: 0,
            totalDuplicateFiles: 0,
            totalReclaimableBytes: 0,
            groups: []
        )
        let outcomes = nodeIds.map { id in
            ApplyOutcome(
                findingID: "space-\(sessionId)-\(id)",
                path: "/Users/test/\(id)",
                status: .trashed,
                bytes: 1_000,
                trashedPath: "/Users/test/.Trash/\(id)",
                reason: nil
            )
        }
        let apply = ApplyReport(
            batchID: "batch-duplicates",
            journalPath: "/tmp/journal-duplicates",
            completedAtUnix: 0,
            trashedCount: UInt64(nodeIds.count),
            trashedBytes: UInt64(nodeIds.count) * 1_000,
            skippedCount: 0,
            failedCount: 0,
            outcomes: outcomes
        )
        return SpaceApplyReport(
            apply: apply,
            prunedCount: UInt32(nodeIds.count),
            rootAllocBytes: 0,
            volume: nil
        )
    }

    func rollback(_ request: RollbackRequest) async throws -> RollbackReport {
        RollbackReport(
            batchID: request.batchID,
            completedAtUnix: 0,
            restoredCount: 0,
            skippedCount: 0,
            failedCount: 0,
            outcomes: []
        )
    }

    func startSpaceDuplicates(
        sessionId: String,
        minBytes: UInt64
    ) async throws -> SpaceDuplicateSnapshot {
        startDuplicateCalls += 1
        return snapshot(status: .scanning, minBytes: minBytes)
    }

    func pollSpaceDuplicates(sessionId: String) async throws -> SpaceDuplicateSnapshot {
        snapshot(status: .completed, minBytes: 1_000_000)
    }

    func cancelSpaceDuplicates(sessionId: String) async throws -> SpaceDuplicateSnapshot {
        cancelDuplicateCalls += 1
        return snapshot(status: .cancelled, minBytes: 1_000_000)
    }

    func listSpaceSnapshots(
        sessionId: String?,
        mountPoint: String?
    ) async throws -> SpaceSnapshotReport {
        SpaceSnapshotReport(mountPoint: "/", apfsSupported: false, snapshots: [], note: nil)
    }

    func getSpaceInsight(sessionId: String) async throws -> SpaceInsightReport {
        SpaceInsightReport(policy: "heuristic", headline: "无诊断", notes: [])
    }

    private func snapshot(
        status: SpaceDuplicateStatus,
        minBytes: UInt64
    ) -> SpaceDuplicateSnapshot {
        SpaceDuplicateSnapshot(
            sessionID: "space-duplicates",
            status: status,
            progress: SpaceDuplicateProgress(
                stage: .finished,
                candidatesCount: 3,
                hashedFiles: 3,
                totalToHash: 3,
                bytesHashed: 3_000,
                groupsFound: status == .completed ? 1 : 0,
                elapsedMs: 10
            ),
            page: status == .completed ? page : nil,
            error: nil
        )
    }

    private static func duplicatePage() -> SpaceDuplicatePage {
        let entries = (1...3).map { id in
            SpaceEntry(
                id: UInt32(id),
                parentID: 0,
                name: "copy-\(id).bin",
                path: "/Users/test/copy-\(id).bin",
                kind: .file,
                tags: [],
                allocBytes: 1_000,
                logicalBytes: 1_000,
                itemCount: 1,
                modifiedUnix: UInt64(id),
                shareRatio: 0.1,
                protected: false,
                protectedReason: nil,
                guide: nil
            )
        }
        let group = SpaceDuplicateGroup(
            groupID: String(repeating: "a", count: 64),
            contentHash: String(repeating: "a", count: 64),
            logicalBytes: 1_000,
            reclaimableBytes: 2_000,
            entries: entries
        )
        return SpaceDuplicatePage(
            minBytes: 1_000_000,
            totalGroups: 1,
            totalDuplicateFiles: 3,
            totalReclaimableBytes: 2_000,
            groups: [group]
        )
    }
}
