import RinseContract

/// 界面上显示的 CPU 读数：最近几次采样的平均。
package struct CPUAverage: Equatable, Sendable {
    /// 使用率 = 100 − 空闲。
    package let usagePercent: Double
    package let systemPercent: Double
    /// 用户态；nice（低优先级用户态）并入这里展示。
    package let userPercent: Double
    package let idlePercent: Double
    /// 这个平均值覆盖了多少秒（各次采样的实际窗口之和，至少 1）。
    package let coveredSeconds: Int
    /// 逻辑核数；取不到时为 0（只影响展示，不影响百分比）。
    package let cores: UInt32

    package init(
        usagePercent: Double,
        systemPercent: Double,
        userPercent: Double,
        idlePercent: Double,
        coveredSeconds: Int,
        cores: UInt32 = 0
    ) {
        self.usagePercent = usagePercent
        self.systemPercent = systemPercent
        self.userPercent = userPercent
        self.idlePercent = idlePercent
        self.coveredSeconds = coveredSeconds
        self.cores = cores
    }
}

/// 最近几次 CPU 采样的滑动窗口。
///
/// 单个 1 秒窗口的读数本身就会跳动，逐秒显示会让人觉得「不准」；活动监视器默认 5 秒才更新一次。
/// 取平均不改变口径，只是不让数字一秒一跳。
struct CPUSampleWindow {
    /// 参与平均的采样数上限。
    static let capacity = 3

    private var samples: [CPUStat] = []

    /// 记入一次采样；超出 ``capacity`` 时丢掉最早的。
    mutating func append(_ sample: CPUStat) {
        samples.append(sample)
        samples.removeFirst(max(0, samples.count - Self.capacity))
    }

    /// 清空：之后的平均从头算起。
    mutating func removeAll() {
        samples.removeAll()
    }

    /// 窗口内各次采样的平均；一次采样都没有时为 `nil`。
    var average: CPUAverage? {
        guard !samples.isEmpty else { return nil }
        let count = Double(samples.count)
        func mean(_ component: KeyPath<CPUStat, Double>) -> Double {
            samples.reduce(0) { $0 + $1[keyPath: component] } / count
        }
        let coveredMilliseconds = samples.reduce(0.0) { $0 + Double($1.windowMs) }
        return CPUAverage(
            usagePercent: mean(\.usagePercent),
            systemPercent: mean(\.systemPercent),
            userPercent: min(100, mean(\.userPercent) + mean(\.nicePercent)),
            idlePercent: mean(\.idlePercent),
            coveredSeconds: max(1, Int((coveredMilliseconds / 1000).rounded())),
            cores: samples.last?.cores ?? 0
        )
    }
}
