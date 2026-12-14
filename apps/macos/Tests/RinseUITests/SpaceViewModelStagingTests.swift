import Foundation
import Testing

@testable import RinseContract
@testable import RinseUI

@MainActor
@Suite("空间暂存级联")
struct SpaceViewModelStagingTests {
    private func entry(
        id: UInt32,
        path: String,
        kind: SpaceNodeKind
    ) -> SpaceEntry {
        SpaceEntry(
            id: id,
            parentID: 0,
            name: (path as NSString).lastPathComponent,
            path: path,
            kind: kind,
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

    @Test func applyingNestedSelectionClearsParentAndChildFromStaging() async {
        let engine = MockSpaceEngine()
        let model = SpaceViewModel(engine: engine)
        await model.startScan()

        let parent = entry(id: 100, path: "/Users/test/Archive", kind: .dir)
        let child = entry(id: 101, path: "/Users/test/Archive/big.bin", kind: .file)
        model.toggleStage(parent)
        model.toggleStage(child)
        #expect(model.stagedEntries.count == 2)

        await model.applyStaged()

        #expect(model.stagedEntries.isEmpty)
        #expect(model.effectiveStagedEntries.isEmpty)
    }
}
