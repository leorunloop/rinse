import Testing

@testable import RinseContract
@testable import RinseUI

/// 空间切片视角：切换类目切片不重扫、直接从切片视角起步时跳过目录加载。
@MainActor
@Suite struct SpaceSlicePerspectiveTests {
    private let engine = MockSpaceEngine()

    @Test func scanStartingAtSlicePerspectiveSkipsDirectoryLoad() async {
        let model = SpaceViewModel(engine: engine)

        await model.startScan(scope: .home, initialMode: .buildArtifacts)

        #expect(model.phase == .browsing)
        #expect(model.mode == .buildArtifacts)
        #expect(await engine.sliceQueries.last?.kind == .buildArtifacts)
        #expect(await engine.listCalls.isEmpty)
        #expect(await engine.startScopes == [.home])
    }

    @Test func newCategorySlicesQueryDistinctKindsWithoutRescanning() async {
        let model = SpaceViewModel(engine: engine)
        await model.startScan()

        await model.selectMode(.buildArtifacts)
        #expect(await engine.sliceQueries.last?.kind == .buildArtifacts)
        await model.selectMode(.mediaProjects)
        #expect(await engine.sliceQueries.last?.kind == .mediaProjects)
        await model.selectMode(.modelImages)
        #expect(await engine.sliceQueries.last?.kind == .modelImages)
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

    @Test func rescanPreservesCurrentSliceMode() async {
        let model = SpaceViewModel(engine: engine)
        await model.startScan(scope: .home, initialMode: .buildArtifacts)

        await model.rescan()

        #expect(model.phase == .browsing)
        #expect(model.mode == .buildArtifacts)
        #expect(await engine.sliceQueries.last?.kind == .buildArtifacts)
        #expect(await engine.listCalls.isEmpty)
        #expect(await engine.startScopes == [.home, .home])
    }

    @Test func scanStartingAtDuplicatesSkipsDirectoryLoad() async {
        let model = SpaceViewModel(engine: engine)

        await model.startScan(scope: .home, initialMode: .duplicates)

        #expect(model.phase == .browsing)
        #expect(model.mode == .duplicates)
        #expect(await engine.listCalls.isEmpty)
    }

    @Test func headerTitleReflectsDirectoryScanVsPerspectiveLookup() {
        #expect(
            SpaceHeaderBar.pageTitle(phase: .scanning, scopeTitle: "主目录", targetMode: .directory)
                == "扫描主目录"
        )
        #expect(
            SpaceHeaderBar.pageTitle(phase: .scanning, scopeTitle: "主目录", targetMode: .buildArtifacts)
                == "查找构建产物"
        )
        #expect(
            SpaceHeaderBar.pageTitle(phase: .browsing, scopeTitle: "主目录", targetMode: .buildArtifacts)
                == "空间"
        )
    }
}
