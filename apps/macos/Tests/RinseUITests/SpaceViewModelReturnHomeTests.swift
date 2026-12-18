import Testing

@testable import RinseContract
@testable import RinseUI

/// 空间页「返回首页」入口：扫描中与浏览结果态都经由同一个返回动作回到初始入口。
@MainActor
@Suite struct SpaceViewModelReturnHomeTests {
    private let engine = MockSpaceEngine()

    @Test func resetToIntroFromBrowsingReleasesTheSessionAndClearsResults() async {
        let model = SpaceViewModel(engine: engine)
        await model.startScan()
        let sessionID = model.activeSessionID
        #expect(model.phase == .browsing)

        await model.resetToIntro()

        #expect(model.phase == .intro)
        #expect(model.activeSessionID == nil)
        #expect(model.snapshot == nil)
        #expect(model.entries.isEmpty)
        #expect(model.breadcrumbs.isEmpty)
        #expect(!model.isScanning)
        #expect(await engine.freedSessions.last == sessionID)
    }

    @Test func cancelFromScanningReturnsHomeThroughTheSameBackEntry() async {
        await engine.setPollingForever()
        let model = SpaceViewModel(engine: engine)
        let scan = Task { await model.startScan() }
        while await engine.pollCount == 0 {
            await Task.yield()
        }
        #expect(model.phase == .scanning)
        #expect(model.scanStartedAt != nil)

        await model.cancelScan()
        await scan.value

        #expect(model.phase == .intro)
        #expect(!model.isScanning)
        #expect(await engine.freedSessions.count == 1)
    }

    @Test func resetToIntroFromBrowsingClearsStagedSelection() async {
        let model = SpaceViewModel(engine: engine)
        await model.startScan()
        let entry = model.entries.first { model.canStage($0) }
        #expect(entry != nil)
        if let entry {
            model.toggleStage(entry)
            #expect(!model.effectiveStagedEntries.isEmpty)
        }

        await model.resetToIntro()

        #expect(model.effectiveStagedEntries.isEmpty)
        #expect(model.phase == .intro)
    }

    @Test func headerShowsBackAndHidesTopNavInScanningAndBrowsingSubpages() {
        #expect(!SpaceHeaderBar.showsBack(in: .intro))
        #expect(SpaceHeaderBar.showsBack(in: .scanning))
        #expect(SpaceHeaderBar.showsBack(in: .browsing))
        #expect(!SpaceHeaderBar.showsBack(in: .failed("读取失败")))

        #expect(SpaceHeaderBar.showsTopNav(in: .intro))
        #expect(!SpaceHeaderBar.showsTopNav(in: .scanning))
        #expect(!SpaceHeaderBar.showsTopNav(in: .browsing))
        #expect(SpaceHeaderBar.showsTopNav(in: .failed("读取失败")))
    }
}
