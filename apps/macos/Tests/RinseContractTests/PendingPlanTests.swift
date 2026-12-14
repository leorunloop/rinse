import Foundation
import Testing

@testable import RinseContract

@Suite struct PendingPlanTests {
    @Test func missingFieldsUseDefaults() throws {
        let plan = try ContractCodec.decodeUnversioned(
            PendingPlanSnapshot.self,
            from: Data("{}".utf8)
        )
        #expect(plan.schemaVersion == 1)
        #expect(plan.runAtUnix == 0)
        #expect(plan.panel == .auto)
        #expect(plan.reclaimableBytes == 0)
        #expect(!plan.dismissed)
        #expect(plan.lastError == nil)
    }

    @Test func unknownPanelFallsBackWithoutThrowing() throws {
        let plan = try ContractCodec.decodeUnversioned(
            PendingPlanSnapshot.self,
            from: Data(
                #"{"panel":"future_panel","reclaimable_bytes":2048,"item_count":2}"#.utf8
            )
        )
        #expect(plan.panel == .unknown)
        #expect(plan.reclaimableBytes == 2048)
        #expect(plan.itemCount == 2)
    }

    @Test func expirationUsesMaximumOfIntervalAndFortyEightHours() {
        let plan = PendingPlanSnapshot(runAtUnix: 1_000, reclaimableBytes: 10, itemCount: 1)
        #expect(!plan.isExpired(now: 1_000 + 48 * 3_600, intervalHours: 24))
        #expect(plan.isExpired(now: 1_000 + 48 * 3_600 + 1, intervalHours: 24))
        #expect(!plan.isExpired(now: 1_000 + 168 * 3_600, intervalHours: 168))
        #expect(plan.isExpired(now: 1_000 + 168 * 3_600 + 1, intervalHours: 168))
        #expect(!plan.isExpired(now: 999, intervalHours: 24))
    }

    @Test func actionableRequiresFreshPositiveUndismissedSuccess() {
        let now: UInt64 = 1_000 + 3_600
        let fresh = PendingPlanSnapshot(
            runAtUnix: 1_000,
            reclaimableBytes: 10,
            itemCount: 1
        )
        #expect(fresh.isActionable(now: now, intervalHours: 24))
        var dismissed = fresh
        dismissed.dismissed = true
        #expect(!dismissed.isActionable(now: now, intervalHours: 24))
        var failed = fresh
        failed.lastError = "扫描失败"
        #expect(!failed.isActionable(now: now, intervalHours: 24))
        var empty = fresh
        empty.itemCount = 0
        #expect(!empty.isActionable(now: now, intervalHours: 24))
        var zero = fresh
        zero.reclaimableBytes = 0
        #expect(!zero.isActionable(now: now, intervalHours: 24))
    }
}
