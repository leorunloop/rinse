import Testing

@testable import RinseContract
@testable import RinseUI

/// 空间页状态机：会话、轮询、目录钻取、切片与引导。
@MainActor
@Suite struct SpaceViewModelTests {
    private let engine = MockSpaceEngine()

    @Test func scanCompletesAndLoadsTheRootDirectory() async {
        let model = SpaceViewModel(engine: engine)

        await model.startScan()

        #expect(model.phase == .browsing)
        #expect(model.snapshot?.status == .completed)
        #expect(model.entries.map(\.name) == ["Library", "Archive.zip"])
        #expect(model.breadcrumbs.map(\.name) == ["Home"])
        #expect(model.totalAllocBytes == 4_000)
        #expect(await engine.startScopes == [.home])
    }

    @Test func drillDownAndBreadcrumbBackUseTheInMemorySession() async {
        let model = SpaceViewModel(engine: engine)
        await model.startScan()
        guard let library = model.entries.first(where: { $0.kind == .dir }) else {
            Issue.record("根目录应包含一个可下钻目录")
            return
        }

        await model.open(library)

        #expect(model.breadcrumbs.map(\.name) == ["Home", "Library"])
        #expect(model.entries.map(\.name) == ["Caches"])
        #expect(model.canGoBack)

        await model.goBack()

        #expect(model.breadcrumbs.map(\.name) == ["Home"])
        #expect(model.entries.map(\.name) == ["Library", "Archive.zip"])
        #expect(await engine.listCalls.count == 3)
    }

    @Test func switchingSlicesAndThresholdsQueryWithoutRescanning() async {
        let model = SpaceViewModel(engine: engine)
        await model.startScan()

        await model.selectMode(.largeFiles)
        #expect(model.entries.map(\.name) == ["Archive.zip"])
        #expect(await engine.sliceQueries.last?.kind == .largeFiles)
        #expect(await engine.sliceQueries.last?.minAllocBytes == 100_000_000)

        await model.selectLargeFileThreshold(500_000_000)
        #expect(await engine.sliceQueries.last?.minAllocBytes == 500_000_000)
        #expect(await engine.startScopes.count == 1)
    }

    @Test func staleAndInstallerSlicesKeepUsingTheSameSession() async {
        let model = SpaceViewModel(engine: engine)
        await model.startScan()
        #expect(model.staleDays == 180)

        await model.selectMode(.staleFiles)
        #expect(await engine.sliceQueries.last?.kind == .staleFiles)
        #expect(await engine.sliceQueries.last?.olderThanDays == 180)

        await model.selectStaleDays(90)
        #expect(await engine.sliceQueries.last?.olderThanDays == 90)

        await model.selectMode(.installersArchives)
        #expect(await engine.sliceQueries.last?.kind == .installersArchives)
        #expect(await engine.sliceQueries.last?.minAllocBytes == nil)
        #expect(await engine.sliceQueries.last?.olderThanDays == nil)
        #expect(await engine.startScopes.count == 1)
    }

    @Test func directoryModeReturnsToTheLastOpenedDirectory() async {
        let model = SpaceViewModel(engine: engine)
        await model.startScan()
        guard let library = model.entries.first(where: { $0.kind == .dir }) else {
            Issue.record("根目录应包含一个可下钻目录")
            return
        }

        await model.open(library)
        await model.selectMode(.largeFiles)
        await model.selectMode(.directory)

        #expect(model.breadcrumbs.map(\.name) == ["Home", "Library"])
        #expect(model.entries.map(\.name) == ["Caches"])
    }

    @Test func cancelStopsPollingAndFreesTheSession() async {
        await engine.setPollingForever()
        let model = SpaceViewModel(engine: engine)
        let scan = Task { await model.startScan() }
        while await engine.pollCount == 0 {
            await Task.yield()
        }

        await model.cancelScan()
        await scan.value

        #expect(model.phase == .intro)
        #expect(!model.isScanning)
        #expect(await engine.cancelledSessions.count == 1)
        #expect(await engine.freedSessions.count == 1)
    }

    @Test func rapidRescanDiscardsTheStaleSession() async {
        await engine.setStartDelay(.seconds(1))
        let model = SpaceViewModel(engine: engine)
        let first = Task { await model.startScan(scope: .home) }
        while await engine.startScopes.count < 1 {
            await Task.yield()
        }
        let second = Task { await model.startScan(scope: .fullDisk) }
        await first.value
        await second.value

        #expect(model.phase == .browsing)
        #expect(model.scope == .fullDisk)
        #expect(await engine.startScopes == [.home, .fullDisk])
        #expect(await engine.freedSessions == ["space-1"])
        #expect(await engine.polledSessions.last == "space-2")
    }

    @Test func protectedGuideInvokesTheNavigationCallback() {
        let model = SpaceViewModel(engine: engine)
        var received: SpaceGuideTarget?
        model.onGuide = { received = $0 }

        model.guide(.clean)

        #expect(received == .clean)
    }

    @Test func stagingStartsEmptyAndDisablesProtectedDatalessEntries() async {
        let model = SpaceViewModel(engine: engine)
        await model.startScan()
        #expect(model.stagedEntries.isEmpty)

        let protected = makeEntry(
            id: 90,
            name: "System",
            path: "/System",
            tags: .protected,
            protected: true
        )
        let dataless = makeEntry(
            id: 91,
            name: "Cloud",
            path: "/Users/test/Cloud",
            tags: .dataless
        )

        model.toggleStage(protected)
        model.toggleStage(dataless)

        #expect(model.stagedEntries.isEmpty)
        #expect(!model.canStage(protected))
        #expect(!model.canStage(dataless))
    }

    @Test func stagingKeepsOnlyTopLevelEntryForNestedSelection() async {
        let model = SpaceViewModel(engine: engine)
        await model.startScan()
        let parent = makeEntry(
            id: 100,
            name: "Archive",
            path: "/Users/test/Archive",
            tags: []
        )
        let child = makeEntry(
            id: 101,
            name: "big.bin",
            path: "/Users/test/Archive/big.bin",
            tags: []
        )

        model.toggleStage(parent)
        model.toggleStage(child)

        #expect(model.stagedEntries.count == 2)
        #expect(model.effectiveStagedEntries.count == 1)
        #expect(model.effectiveStagedEntries.first?.id == parent.id)
        #expect(model.stagedAllocBytes == parent.allocBytes)
    }

    @Test func applyingStagingUpdatesVolumeAndRunsMutationCallback() async {
        let model = SpaceViewModel(engine: engine)
        await model.startScan()
        guard let archive = model.entries.first(where: { $0.kind == .file }) else {
            Issue.record("根目录应包含 Archive.zip")
            return
        }
        model.toggleStage(archive)

        let counter = MutationCounter()
        model.onMutated = { counter.increment() }
        await model.applyStaged()

        #expect(model.lastApplyReport?.apply.trashedCount == 1)
        #expect(model.stagedEntries.isEmpty)
        #expect(model.snapshot?.volume?.scannedBytes == 3_000)
        #expect(counter.value == 1)
    }

    @Test func rollbackUsesTheApplyBatchAndRescans() async {
        let model = SpaceViewModel(engine: engine)
        await model.startScan()
        guard let archive = model.entries.first(where: { $0.kind == .file }) else {
            Issue.record("根目录应包含 Archive.zip")
            return
        }
        model.toggleStage(archive)
        await model.applyStaged()
        await model.rollbackLastApply()

        #expect(await engine.rollbackBatches == ["batch-space"])
        #expect(model.lastRollbackReport?.restoredCount == 1)
        #expect(await engine.startScopes.count == 2)
    }

    private func makeEntry(
        id: UInt32,
        name: String,
        path: String,
        tags: SpaceTagFlags,
        protected: Bool = false
    ) -> SpaceEntry {
        SpaceEntry(
            id: id,
            parentID: 0,
            name: name,
            path: path,
            kind: .file,
            tags: tags,
            allocBytes: 1_000,
            logicalBytes: 1_000,
            itemCount: 1,
            modifiedUnix: 0,
            shareRatio: 0.1,
            protected: protected,
            protectedReason: nil,
            guide: nil
        )
    }
}

/// 内存里的空间内核：所有结果预先摆好，并记录调用。
actor MockSpaceEngine: SpaceEngine {
    private(set) var startScopes: [SpaceScanScope] = []
    private(set) var listCalls: [(UInt32, SpaceSortBy)] = []
    private(set) var sliceQueries: [SpaceSliceQuery] = []
    private(set) var cancelledSessions: [String] = []
    private(set) var freedSessions: [String] = []
    private(set) var pollCount = 0
    private(set) var polledSessions: [String] = []
    var insightCallCount = 0
    var snapshotCallCount = 0
    private(set) var appliedNodeIDs: [[UInt32]] = []
    private(set) var rollbackBatches: [String] = []
    private var pollingForever = false
    private var startDelay: Duration = .zero

    private let homeID: UInt32 = 0
    private let libraryID: UInt32 = 1
    private let cachesID: UInt32 = 2

    func setPollingForever() {
        pollingForever = true
    }

    func setStartDelay(_ delay: Duration) {
        startDelay = delay
    }

    func startSpaceScan(scope: SpaceScanScope) async throws -> SpaceScanStartResponse {
        startScopes.append(scope)
        let sessionID = "space-\(startScopes.count)"
        if startDelay > .zero {
            try? await Task.sleep(for: startDelay)
        }
        return SpaceScanStartResponse(sessionID: sessionID, status: .scanning)
    }

    func pollSpaceScan(sessionId: String) async throws -> SpaceScanSnapshot {
        pollCount += 1
        polledSessions.append(sessionId)
        if pollingForever {
            return snapshot(status: .scanning)
        }
        return snapshot(status: .completed)
    }

    func cancelSpaceScan(sessionId: String) async throws -> SpaceScanSnapshot {
        cancelledSessions.append(sessionId)
        return snapshot(status: .cancelled)
    }

    func listSpaceChildren(
        sessionId: String,
        nodeId: UInt32,
        sort: SpaceSortBy,
        limit: UInt32
    ) async throws -> SpaceChildrenPage {
        listCalls.append((nodeId, sort))
        switch nodeId {
        case homeID:
            return SpaceChildrenPage(
                nodeID: homeID,
                breadcrumbs: [SpaceBreadcrumbItem(id: homeID, name: "Home", path: "/Users/test")],
                totalAllocBytes: 4_000,
                totalCount: 2,
                entries: [
                    entry(id: libraryID, name: "Library", kind: .dir, alloc: 3_000),
                    entry(id: 3, name: "Archive.zip", kind: .file, alloc: 1_000),
                ]
            )
        case libraryID:
            return SpaceChildrenPage(
                nodeID: libraryID,
                breadcrumbs: [
                    SpaceBreadcrumbItem(id: homeID, name: "Home", path: "/Users/test"),
                    SpaceBreadcrumbItem(id: libraryID, name: "Library", path: "/Users/test/Library"),
                ],
                totalAllocBytes: 3_000,
                totalCount: 1,
                entries: [entry(id: cachesID, name: "Caches", kind: .dir, alloc: 3_000)]
            )
        default:
            return SpaceChildrenPage(
                nodeID: nodeId,
                breadcrumbs: [],
                totalAllocBytes: 0,
                totalCount: 0,
                entries: []
            )
        }
    }

    func querySpaceSlice(sessionId: String, query: SpaceSliceQuery) async throws -> SpaceSlicePage {
        sliceQueries.append(query)
        return SpaceSlicePage(
            kind: query.kind,
            minAllocBytes: query.minAllocBytes ?? 0,
            olderThanDays: query.olderThanDays,
            totalCount: 1,
            totalAllocBytes: 1_000,
            entries: [entry(id: 3, name: "Archive.zip", kind: .file, alloc: 1_000)]
        )
    }

    func freeSpaceSession(sessionId: String) async throws -> SpaceSessionFreeResponse {
        freedSessions.append(sessionId)
        return SpaceSessionFreeResponse(released: true)
    }
    func applySpaceNodes(sessionId: String, nodeIds: [UInt32]) async throws -> SpaceApplyReport {
        appliedNodeIDs.append(nodeIds)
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
            batchID: "batch-space",
            journalPath: "/tmp/journal-space",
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
            rootAllocBytes: 1_000,
            volume: SpaceVolumeSummary(
                totalBytes: 10_000,
                scannedBytes: 3_000,
                purgeableBytes: 1_000,
                availableBytes: 5_000,
                unscannedOrProtectedBytes: 2_000,
                inaccessibleDirCount: 0
            )
        )
    }

    func rollback(_ request: RollbackRequest) async throws -> RollbackReport {
        rollbackBatches.append(request.batchID)
        return RollbackReport(
            batchID: request.batchID,
            completedAtUnix: 0,
            restoredCount: 1,
            skippedCount: 0,
            failedCount: 0,
            outcomes: []
        )
    }

    private func snapshot(status: SpaceScanStatus) -> SpaceScanSnapshot {
        SpaceScanSnapshot(
            sessionID: "space-test",
            status: status,
            progress: SpaceScanProgress(
                dirsScanned: 1,
                filesScanned: 2,
                bytesScanned: 4_000,
                currentPath: "/Users/test",
                elapsedMs: 140,
                inaccessibleDirCount: 0
            ),
            volume: SpaceVolumeSummary(
                totalBytes: 10_000,
                scannedBytes: 4_000,
                purgeableBytes: 1_000,
                availableBytes: 4_000,
                unscannedOrProtectedBytes: 1_000,
                inaccessibleDirCount: 0
            ),
            rootID: homeID,
            totalNodes: 3,
            error: nil
        )
    }

    private func entry(
        id: UInt32,
        name: String,
        kind: SpaceNodeKind,
        alloc: UInt64
    ) -> SpaceEntry {
        SpaceEntry(
            id: id,
            parentID: id == libraryID ? homeID : libraryID,
            name: name,
            path: "/Users/test/\(name)",
            kind: kind,
            tags: [],
            allocBytes: alloc,
            logicalBytes: alloc,
            itemCount: 1,
            modifiedUnix: 0,
            shareRatio: 0.5,
            protected: false,
            protectedReason: nil,
            guide: nil
        )
    }
}

extension FakeEngine {
    func startSpaceScan(scope: SpaceScanScope) async throws -> SpaceScanStartResponse {
        throw FakeEngineFailure("未配置空间扫描")
    }

    func pollSpaceScan(sessionId: String) async throws -> SpaceScanSnapshot {
        throw FakeEngineFailure("未配置空间轮询")
    }

    func cancelSpaceScan(sessionId: String) async throws -> SpaceScanSnapshot {
        throw FakeEngineFailure("未配置空间取消")
    }

    func listSpaceChildren(
        sessionId: String,
        nodeId: UInt32,
        sort: SpaceSortBy,
        limit: UInt32
    ) async throws -> SpaceChildrenPage {
        throw FakeEngineFailure("未配置空间目录")
    }

    func querySpaceSlice(sessionId: String, query: SpaceSliceQuery) async throws -> SpaceSlicePage {
        throw FakeEngineFailure("未配置空间切片")
    }

    func applySpaceNodes(sessionId: String, nodeIds: [UInt32]) async throws -> SpaceApplyReport {
        throw FakeEngineFailure("未配置空间清理")
    }

    func freeSpaceSession(sessionId: String) async throws -> SpaceSessionFreeResponse {
        throw FakeEngineFailure("未配置空间释放")
    }
}
