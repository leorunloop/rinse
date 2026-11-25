import Foundation

// 与 `rinse-core` 的 JSON 契约（schema_version = 2）一一对应。
// 解码时用 `.convertFromSnakeCase`，所以这里只写驼峰字段名。字段含义以
// docs/架构设计/004-数据契约.md 为准，这里只注明 Swift 侧需要知道的口径。

// MARK: - 系统状态

struct StatusReport: Decodable {
    let schemaVersion: Int
    let home: String
    /// 没有 CPU 采样时为 `nil`（**不是 0%**）：首次采样、或采样间隔不合格。
    let cpu: CpuStat?
    let disk: DiskStat
    let memory: MemoryStat
    let fullDiskAccess: FullDiskAccess
}

/// 一次 CPU 采样。百分比已在 Rust 侧由累计 tick 差分算出，Swift 侧不做算术。
struct CpuStat: Decodable {
    let userPercent: Double
    let systemPercent: Double
    let idlePercent: Double
    let nicePercent: Double
    let windowMs: UInt64
    let cores: UInt32

    /// 使用率 = 100 − 空闲。
    var usagePercent: Double {
        min(100, max(0, userPercent + systemPercent + nicePercent))
    }

    /// 明细行里的「用户」：nice（低优先级用户态）并入用户态展示。
    var displayUserPercent: Double {
        min(100, userPercent + nicePercent)
    }
}

struct DiskStat: Decodable {
    let totalBytes: UInt64
    /// `statfs` 的 `f_bavail`：现在真写得进去的字节数。
    let availableBytes: UInt64
    /// 含可清除空间的可用量（与 Finder 的「可用」一致）。
    let importantAvailableBytes: UInt64
    let volume: String

    /// 可清除空间：系统可以回收、但尚未回收的字节数。
    var purgeableBytes: UInt64 {
        importantAvailableBytes > availableBytes ? importantAvailableBytes - availableBytes : 0
    }

    var availablePercent: Double { percent(importantAvailableBytes, of: totalBytes) }
}

struct MemoryStat: Decodable {
    let totalBytes: UInt64
    /// App 内存 = 匿名页 − 可清除页。
    let appBytes: UInt64
    /// 联动内存（wired）：内核驻留、不可换出。
    let wiredBytes: UInt64
    /// 被压缩内存：压缩器占用的物理页。
    let compressedBytes: UInt64
    /// 文件缓存：内核可随时回收，**不计入已用**。
    let fileCacheBytes: UInt64
    /// macOS 的 swap 是动态增长的，总分配量可以是 0。
    let swapTotalBytes: UInt64
    let swapUsedBytes: UInt64
    /// 内存压力等级，来自内核；macOS 只给等级、不给百分比。
    let pressure: PressureLevel

    /// 已用 = App + 联动 + 被压缩（活动监视器口径）。
    var usedBytes: UInt64 { appBytes + wiredBytes + compressedBytes }

    var usedPercent: Double { percent(usedBytes, of: totalBytes) }
}

/// 百分比换算：分母为 0 时返回 0（不是 NaN），并夹到 0–100，与 Rust 侧口径一致。
private func percent(_ part: UInt64, of whole: UInt64) -> Double {
    guard whole > 0 else { return 0 }
    return min(100, max(0, Double(part) / Double(whole) * 100))
}

// MARK: - 扫描计划

struct ScanPlan: Decodable {
    let schemaVersion: Int
    let panel: String
    /// 全部候选项，含未入选的。
    let findings: [Finding]
    /// 本档位会处理的项。
    let selected: [SelectedItem]
    /// 未入选的项与原因。
    let skipped: [SkipNote]
    /// 入选项的字节之和。
    let reclaimableBytes: UInt64
    let dispatch: DispatchTrace
    let scan: ScanStats

    /// 结果只是下界：有目录读不到，或时限内没扫完。
    var isLowerBound: Bool {
        scan.partial || scan.unreadableDirs > 0
    }
}

struct Finding: Decodable, Identifiable {
    let id: String
    let path: String
    let kind: EntryKind
    let bytes: UInt64
    let risk: Risk
    /// 距最后一次变动的天数；无法得知时为 `nil`。
    let ageDays: Int?
}

struct SelectedItem: Decodable {
    /// 对应 `Finding.id`。
    let findingId: String
}

struct SkipNote: Decodable {
    let path: String
    /// 给人看的原因，不要解析它做逻辑。
    let reason: String
}

/// 选档留痕：这次的档位是怎么定的。
struct DispatchTrace: Decodable {
    /// 给人看的选档理由，至少一条。
    let reasons: [String]
}

struct ScanStats: Decodable {
    let files: UInt64
    let elapsedMs: UInt64
    /// 遍历实现的名字（`fast` / `portable`），只用于展示。
    let walker: String
    /// 因时间预算提前收尾时为 `true`。
    let partial: Bool
    /// 读不到的目录数。
    let unreadableDirs: UInt64
}

// MARK: - 请求

/// 扫描请求体：与 `rinse.h` 里 `rinse_scan_json` 描述的 JSON 一致。
struct ScanRequest: Encodable {
    let home: String
    let panel: RinsePanel
    let walker: String
    let maxSeconds: Int?

    enum CodingKeys: String, CodingKey {
        case home, panel, walker
        case maxSeconds = "max_seconds"
    }
}
