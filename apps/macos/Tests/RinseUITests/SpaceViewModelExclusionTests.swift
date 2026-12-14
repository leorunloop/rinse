import Testing

@testable import RinseContract
@testable import RinseUI

/// 排除路径对空间暂存队列的级联清理。
@MainActor
@Suite struct SpaceViewModelExclusionTests {
    private let engine = MockSpaceEngine()

    @Test func exclusionCascadesStagedDescendantsWithoutRescanning() async {
        let model = SpaceViewModel(engine: engine)
        await model.startScan()
        let parent = entry(id: 110, name: "Archive", path: "/Users/test/Archive")
        let child = entry(id: 111, name: "a.zip", path: "/Users/test/Archive/a.zip")
        model.toggleStage(child)
        model.toggleStage(parent)
        #expect(model.stagedEntries.count == 2)

        await model.reloadAfterExclusion(parent)

        #expect(model.stagedEntries.isEmpty)
        #expect(await engine.startScopes.count == 1)
    }

    private func entry(id: UInt32, name: String, path: String) -> SpaceEntry {
        SpaceEntry(
            id: id,
            parentID: 0,
            name: name,
            path: path,
            kind: .file,
            tags: [],
            allocBytes: 1_000,
            logicalBytes: 1_000,
            itemCount: 1,
            modifiedUnix: 0,
            shareRatio: 0.1,
            protected: false,
            protectedReason: nil,
            guide: nil
        )
    }
}
