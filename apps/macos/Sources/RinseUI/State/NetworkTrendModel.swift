import Observation
import RinseContract

/// 最近 60 秒网络上下行吞吐历史（字节/秒），供实时微曲线图独立订阅。
@MainActor
@Observable
package final class NetworkTrendModel {
    static let capacity = 60

    package struct Sample: Equatable, Sendable {
        package let rxBytesPerSec: UInt64
        package let txBytesPerSec: UInt64
    }

    package private(set) var samples: [Sample] = []
    package private(set) var peakBytesPerSec: UInt64 = 0

    package init() {}

    func append(_ stat: NetworkStat?) {
        guard let stat, let rx = stat.rxBytesPerSec, let tx = stat.txBytesPerSec else {
            return
        }
        let incomingPeak = max(rx, tx)
        samples.append(Sample(rxBytesPerSec: rx, txBytesPerSec: tx))
        if samples.count > Self.capacity {
            let overflow = samples.count - Self.capacity
            let evictedPeak = samples.prefix(overflow).reduce(UInt64(0)) { current, item in
                max(current, max(item.rxBytesPerSec, item.txBytesPerSec))
            }
            samples.removeFirst(overflow)
            if incomingPeak >= peakBytesPerSec {
                peakBytesPerSec = incomingPeak
            } else if evictedPeak >= peakBytesPerSec {
                peakBytesPerSec = samples.reduce(0) { current, item in
                    max(current, max(item.rxBytesPerSec, item.txBytesPerSec))
                }
            }
        } else if incomingPeak > peakBytesPerSec {
            peakBytesPerSec = incomingPeak
        }
    }

    func removeAll() {
        guard !samples.isEmpty || peakBytesPerSec != 0 else { return }
        samples.removeAll()
        peakBytesPerSec = 0
    }
}
