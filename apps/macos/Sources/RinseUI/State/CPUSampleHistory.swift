import Observation
import RinseContract

/// 最近 60 秒 CPU 使用率样本的历史（只保留使用率与窗口时长，用于趋势折线）。
///
/// 与 ``CPUSampleWindow``（容量 3、平滑展示数字）刻意分开：两者语义不同，互不干扰。
struct CPUSampleHistory: Equatable, Sendable {
    private struct Entry: Equatable, Sendable {
        let usagePercent: Double
        let windowMs: UInt64
    }

    /// 趋势窗容纳的最大样本数（1 Hz 下对应约 60 秒）。
    static let capacity = 60

    private var entries: [Entry] = []

    /// 已记录的各帧 CPU 使用率（0–100），按时间从旧到新排列。
    var usagePercents: [Double] {
        entries.map(\.usagePercent)
    }

    /// 当前已记录的样本数。
    var count: Int {
        entries.count
    }

    /// 没有任何样本时为 `true`。
    var isEmpty: Bool {
        entries.isEmpty
    }

    /// 是否已达到 60 样本上限。
    var isFull: Bool {
        entries.count >= Self.capacity
    }

    /// 已有样本实际覆盖的秒数（无样本时为 0，有样本时至少为 1）。
    var coveredSeconds: Int {
        guard !entries.isEmpty else { return 0 }
        let totalMilliseconds = entries.reduce(0.0) { $0 + Double($1.windowMs) }
        return max(1, Int((totalMilliseconds / 1_000).rounded()))
    }

    /// 记入一次采样；超出 ``capacity`` 时丢弃最早的样本。
    mutating func append(_ sample: CPUStat) {
        append(usagePercent: sample.usagePercent, windowMs: sample.windowMs)
    }

    /// 记入一次使用率与窗口时长；使用率夹取到 0–100。
    mutating func append(usagePercent: Double, windowMs: UInt64) {
        let clamped = min(100, max(0, usagePercent))
        entries.append(Entry(usagePercent: clamped, windowMs: windowMs))
        entries.removeFirst(max(0, entries.count - Self.capacity))
    }

    /// 清空历史：窗口隐藏或系统睡眠恢复后从 0 秒重新累积，不把前后采样硬连成假折线。
    mutating func removeAll() {
        entries.removeAll()
    }
}

/// 供 `CPUTrendView` 单独订阅的可观察状态切片，避免 1 Hz 趋势刷新触发整屏重建。
@MainActor
@Observable
package final class CPUTrendModel {
    @ObservationIgnored private var history = CPUSampleHistory()

    /// 最近最多 60 帧的 CPU 使用率（0–100）。
    package private(set) var samples: [Double] = []
    /// 当前趋势线实际覆盖的秒数（空态为 0）。
    package private(set) var coveredSeconds = 0
    /// 是否已累积满 60 帧。
    package private(set) var isFull = false

    package init() {}

    func append(_ sample: CPUStat) {
        history.append(sample)
        sync()
    }

    func removeAll() {
        guard !history.isEmpty else { return }
        history.removeAll()
        sync()
    }

    private func sync() {
        samples = history.usagePercents
        coveredSeconds = history.coveredSeconds
        isFull = history.isFull
    }
}
