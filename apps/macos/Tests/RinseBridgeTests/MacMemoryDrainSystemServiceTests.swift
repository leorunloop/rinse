import Testing

@testable import RinseBridge

/// 温和退出轮询的纯判定：对象终止与从运行列表消失都算已退出。
@Suite struct MacMemoryDrainSystemServiceTests {
    @Test func terminatedAppCountsAsExited() {
        #expect(MacMemoryDrainSystemService.hasExited(appTerminated: true, stillPresent: true))
    }

    @Test func disappearedAppCountsAsExitedEvenIfObjectIsNotTerminated() {
        #expect(MacMemoryDrainSystemService.hasExited(appTerminated: false, stillPresent: false))
    }

    @Test func liveAppDoesNotCountAsExited() {
        #expect(!MacMemoryDrainSystemService.hasExited(appTerminated: false, stillPresent: true))
    }

    @Test func terminatedAndDisappearedAlsoCountsAsExited() {
        #expect(MacMemoryDrainSystemService.hasExited(appTerminated: true, stillPresent: false))
    }
}
