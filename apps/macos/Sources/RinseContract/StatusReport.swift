// `status` 载荷（`rinse_status_json` / `rinse_sample_json`，与 `rinse status --json` 同一份）里
// 界面用到的部分。没用到的字段不声明：契约允许消费方忽略它们。
//
// 字段含义以 Rust 侧 `rinse-core` 的 `StatusReport` 为准；键名由 ContractCodec 统一从 snake_case 转换。
// 已用、可清除、各个百分比不在 JSON 里，按 Rust 侧同名方法的公式在这里算，结果一致。

/// 系统状态。
package struct StatusReport: Decodable, Equatable, Sendable {
    /// 实际生效的 home（`RINSE_HOME` 优先于 `$HOME`）。
    package let home: String
    /// 没有 CPU 采样时为 `nil`（**不是 0%**）：瞬时读数、首次采样、或采样间隔不合格。
    package let cpu: CPUStat?
    /// 磁盘容量与两种「可用」。
    package let disk: DiskStat
    /// 内存分解与 swap。
    package let memory: MemoryStat
    /// 是否已获得完全磁盘访问；没有它，部分目录读不到。
    package let fullDiskAccess: FullDiskAccess
}

/// 一次 CPU 采样。四态百分比由内核从累计 tick 的差分算出，这里不做差分。
package struct CPUStat: Decodable, Equatable, Sendable {
    /// 用户态（不含 nice）。
    package let userPercent: Double
    /// 内核态。
    package let systemPercent: Double
    /// 空闲。
    package let idlePercent: Double
    /// 低优先级（nice）用户态。
    package let nicePercent: Double
    /// 实际采样窗口（毫秒）。
    package let windowMs: UInt64

    /// 使用率 = 用户 + 内核 + nice，即 100 − 空闲。
    package var usagePercent: Double {
        clampedPercent(userPercent + systemPercent + nicePercent)
    }
}

/// 磁盘容量。两个「可用」并存：一个是现在真写得进去的，一个把可清除空间也算上。
package struct DiskStat: Decodable, Equatable, Sendable {
    /// 容器总量（`statfs` 的 `f_blocks * f_bsize`），百分比的分母。
    package let totalBytes: UInt64
    /// `statfs` 的 `f_bavail`：现在真写得进去的字节数。
    package let availableBytes: UInt64
    /// 含可清除空间的可用量（与 Finder 的「可用」一致）。
    package let importantAvailableBytes: UInt64

    /// 可清除空间：系统可以回收、但尚未回收的字节数。
    package var purgeableBytes: UInt64 {
        importantAvailableBytes > availableBytes ? importantAvailableBytes - availableBytes : 0
    }

    /// 可用百分比（0–100），口径同 ``importantAvailableBytes``。
    package var availablePercent: Double {
        percent(importantAvailableBytes, of: totalBytes)
    }
}

/// 内存与 swap。
package struct MemoryStat: Decodable, Equatable, Sendable {
    /// 物理内存总量（`hw.memsize`）。
    package let totalBytes: UInt64
    /// App 内存 = 匿名页 − 可清除页。
    package let appBytes: UInt64
    /// 联动内存（wired）：内核驻留、不可换出。
    package let wiredBytes: UInt64
    /// 被压缩内存：压缩器占用的物理页。
    package let compressedBytes: UInt64
    /// macOS 的 swap 是动态增长的，总分配量可以是 0。
    package let swapTotalBytes: UInt64
    /// swap 已用量；只报字节，占比仅供展示，不是压力信号。
    package let swapUsedBytes: UInt64
    /// 内存压力等级，来自内核；macOS 只给等级、不给百分比。
    package let pressure: PressureLevel

    /// 已用 = App + 联动 + 被压缩（活动监视器口径）。文件缓存可随时回收，不计入。
    package var usedBytes: UInt64 {
        saturatingSum(appBytes, wiredBytes, compressedBytes)
    }

    /// 已用百分比（0–100）。
    package var usedPercent: Double {
        percent(usedBytes, of: totalBytes)
    }
}

/// 内存压力等级。
package enum PressureLevel: String, LenientDecodable {
    case normal
    case warning
    case critical
    /// 内核没给出等级，或是本 App 不认识的取值。
    case unknown
}

/// 完全磁盘访问状态。
package enum FullDiskAccess: String, LenientDecodable {
    case granted
    case denied
    /// 用来探测的目录都不存在、无从判断，或是本 App 不认识的取值。
    case unknown
}

/// `part` 占 `whole` 的百分比：分母为 0 时是 0（不是 NaN），并夹到 0–100。
private func percent(_ part: UInt64, of whole: UInt64) -> Double {
    guard whole > 0 else { return 0 }
    return clampedPercent(Double(part) / Double(whole) * 100)
}

private func clampedPercent(_ value: Double) -> Double {
    min(100, max(0, value))
}

/// 求和，溢出时停在上限：读数再离谱也不该让界面崩溃。
private func saturatingSum(_ values: UInt64...) -> UInt64 {
    values.reduce(0) { sum, value in
        let (total, didOverflow) = sum.addingReportingOverflow(value)
        return didOverflow ? .max : total
    }
}
