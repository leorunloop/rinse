import Testing

@testable import RinseContract
@testable import RinseUI

/// 网络 60 帧滚动历史与 O(1) 峰值跟踪。
@MainActor
@Suite struct NetworkTrendModelTests {
    @Test func ignoresNilAndMissingRateFrames() {
        let model = NetworkTrendModel()
        model.append(nil)
        model.append(NetworkStat(rxBytesPerSec: nil, txBytesPerSec: 100, totalRxBytes: 0, totalTxBytes: 0))
        model.append(NetworkStat(rxBytesPerSec: 100, txBytesPerSec: nil, totalRxBytes: 0, totalTxBytes: 0))

        #expect(model.samples.isEmpty)
        #expect(model.peakBytesPerSec == 0)
    }

    @Test func rollsAtSixtySamplesAndUpdatesPeakOnEvictionAndClear() {
        let model = NetworkTrendModel()

        // 首帧设置大峰值，随后再灌入 60 帧较小流量使其恰好滚出窗口。
        model.append(NetworkStat(rxBytesPerSec: 500_000, txBytesPerSec: 120_000, totalRxBytes: 0, totalTxBytes: 0))
        #expect(model.peakBytesPerSec == 500_000)

        for idx in 1...NetworkTrendModel.capacity {
            let rx = UInt64(idx * 1_000)
            let tx = UInt64(idx * 500)
            model.append(NetworkStat(rxBytesPerSec: rx, txBytesPerSec: tx, totalRxBytes: 0, totalTxBytes: 0))
        }

        #expect(model.samples.count == NetworkTrendModel.capacity)
        #expect(model.samples.first?.rxBytesPerSec == 1_000)
        #expect(model.samples.last?.rxBytesPerSec == UInt64(NetworkTrendModel.capacity * 1_000))
        #expect(model.peakBytesPerSec == UInt64(NetworkTrendModel.capacity * 1_000))

        model.removeAll()
        #expect(model.samples.isEmpty)
        #expect(model.peakBytesPerSec == 0)
    }
}
