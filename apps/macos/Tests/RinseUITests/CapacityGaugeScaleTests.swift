import CoreGraphics
import Testing

@testable import RinseContract
@testable import RinseUI

/// 容量轴自适应刻度步长与极端比例几何计算。
@Suite struct CapacityGaugeScaleTests {
    private static let gb: UInt64 = 1_000_000_000

    @Test(arguments: [
        (UInt64(256), UInt64(50), ["0", "50", "100", "150", "200", "256.0 GB"]),
        (UInt64(512), UInt64(100), ["0", "100", "200", "300", "400", "512.0 GB"]),
        (UInt64(2_000), UInt64(500), ["0", "500", "1,000", "1,500", "2000.0 GB"]),
        (UInt64(4_000), UInt64(1_000), ["0", "1,000", "2,000", "3,000", "4000.0 GB"]),
    ])
    func adaptiveStepCoversStandardMacCapacitiesWithFourToSixVisibleLabels(
        totalGB: UInt64,
        expectedStepGB: UInt64,
        expectedVisibleLabels: [String]
    ) {
        let scale = CapacityGaugeScale.make(totalBytes: totalGB * Self.gb)
        let visibleLabels = scale.ticks.filter(\.showsLabel).map(\.label)

        #expect(scale.stepBytes == expectedStepGB * Self.gb)
        #expect(visibleLabels == expectedVisibleLabels)
        #expect((4...6).contains(visibleLabels.count))
    }

    @Test func nativeContainerCapacityProducesExpectedFiveLabels() {
        let scale = CapacityGaugeScale.make(totalBytes: 994_610_155_520)
        let visibleLabels = scale.ticks.filter(\.showsLabel).map(\.label)

        #expect(scale.stepBytes == 250 * Self.gb)
        #expect(visibleLabels == ["0", "250", "500", "750", "994.6 GB"])
    }

    @Test func zeroTotalBytesProducesEmptyScaleAndEmptyLayout() {
        let disk = DiskStat(totalBytes: 0, availableBytes: 0, importantAvailableBytes: 0)
        let scale = CapacityGaugeScale.make(totalBytes: disk.totalBytes)
        let layout = CapacityGaugeLayout.compute(disk: disk, axisWidth: 400)

        #expect(scale.ticks.isEmpty)
        #expect(layout.used == nil)
        #expect(layout.writable == nil)
        #expect(layout.purgeable == nil)
        #expect(layout.purgeableMidX == nil)
    }

    @Test func zeroPurgeableBytesHidesPurgeableSegment() {
        let disk = DiskStat(totalBytes: 1_000, availableBytes: 600, importantAvailableBytes: 600)
        let layout = CapacityGaugeLayout.compute(disk: disk, axisWidth: 400, gap: 2, minPurgeableWidth: 2)

        #expect(layout.used != nil)
        #expect(layout.writable != nil)
        #expect(layout.purgeable == nil)
        #expect(layout.purgeableMidX == nil)
        if let used = layout.used, let writable = layout.writable {
            #expect(abs(used.width + writable.width + 2 - 400) < 0.001)
        }
    }

    @Test func tinyPositivePurgeableBytesGetsTwoPointFloorWhileConservingTotalWidth() {
        let disk = DiskStat(
            totalBytes: 1_000_000_000_000,
            availableBytes: 600_000_000_000,
            importantAvailableBytes: 600_001_000_000
        )
        let layout = CapacityGaugeLayout.compute(disk: disk, axisWidth: 400, gap: 2, minPurgeableWidth: 2)

        #expect(layout.purgeable?.width == 2)
        if let used = layout.used, let writable = layout.writable, let purgeable = layout.purgeable {
            #expect(abs(used.width + writable.width + purgeable.width + 4 - 400) < 0.001)
            #expect(abs((purgeable.minX + purgeable.width) - 400) < 0.001)
        }
    }

    @Test func extremeFullAndEmptyDisksRenderWithoutGapsOrOverflow() {
        let fullDisk = DiskStat(totalBytes: 1_000, availableBytes: 0, importantAvailableBytes: 0)
        let fullLayout = CapacityGaugeLayout.compute(disk: fullDisk, axisWidth: 400, gap: 2, minPurgeableWidth: 2)
        #expect(fullLayout.used?.minX == 0)
        #expect(fullLayout.used?.width == 400)
        #expect(fullLayout.writable == nil)
        #expect(fullLayout.purgeable == nil)

        let emptyDisk = DiskStat(totalBytes: 1_000, availableBytes: 1_000, importantAvailableBytes: 1_000)
        let emptyLayout = CapacityGaugeLayout.compute(disk: emptyDisk, axisWidth: 400, gap: 2, minPurgeableWidth: 2)
        #expect(emptyLayout.used == nil)
        #expect(emptyLayout.writable?.minX == 0)
        #expect(emptyLayout.writable?.width == 400)
        #expect(emptyLayout.purgeable == nil)
    }
}
