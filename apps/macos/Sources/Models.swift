import Foundation

// 与 `rinse-core` 的 JSON 契约（schema_version = 2）一一对应。
// 解码时用 `.convertFromSnakeCase`，所以这里只写驼峰字段名；新增字段保持可选即可前向兼容。

struct StatusReport: Decodable {
    let schemaVersion: Int
    let home: String
    /// 瞬时读数没有 CPU 采样时为 `nil`（**不是 0%**）；FFI 的 status 走瞬时路径。
    let cpu: CpuStat?
    let disk: DiskStat
    let memory: MemoryStat
    let fullDiskAccess: String
}

/// 一次 CPU 采样。百分比已在 Rust 侧由累计 tick 差分算出，Swift 侧不做算术。
struct CpuStat: Decodable {
    let userPercent: Double
    let systemPercent: Double
    let idlePercent: Double
    let nicePercent: Double
    let windowMs: UInt64
    let cores: UInt32

    /// 使用率 = 100 − 空闲；`nice` 并入用户态展示（契约里仍保留独立字段）。
    var usagePercent: Double {
        min(100, max(0, userPercent + systemPercent + nicePercent))
    }

    /// 明细行里的「用户」：桌面上 nice 几乎总是 0，但仍按分析稿 §D1 并入用户态。
    var displayUserPercent: Double {
        min(100, userPercent + nicePercent)
    }
}

struct DiskStat: Decodable {
    let totalBytes: UInt64
    /// `statfs` 的 `f_bavail`：现在真写得进去的字节数。
    let availableBytes: UInt64
    /// 含可清除空间的可用量（CoreFoundation 的 important-usage 口径，与 Finder 一致）。
    let importantAvailableBytes: UInt64
    let volume: String

    /// 可清除空间：可清除但尚未清除的字节数。核心侧已保证 `important >= available`，这里再兜底。
    var purgeableBytes: UInt64 {
        importantAvailableBytes > availableBytes ? importantAvailableBytes - availableBytes : 0
    }

    /// 已用 = 总量 − 含可清除的可用量，让「可用 / 已用 / 百分比」三个数字自洽。
    var usedBytes: UInt64 {
        totalBytes > importantAvailableBytes ? totalBytes - importantAvailableBytes : 0
    }

    var usedPercent: Double { percent(usedBytes, of: totalBytes) }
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

    var availableBytes: UInt64 { totalBytes > usedBytes ? totalBytes - usedBytes : 0 }

    var usedPercent: Double { percent(usedBytes, of: totalBytes) }
    var availablePercent: Double { percent(availableBytes, of: totalBytes) }

    /// swap 总量是动态的，这个百分比只用于展示「已分配里用了多少」，不当压力信号。
    var swapUsedPercent: Double { percent(swapUsedBytes, of: swapTotalBytes) }
}

/// 内存压力等级。只做标签映射，不使用任何自算公式。
enum PressureLevel: String, Decodable {
    case normal
    case warning
    case critical
    case unknown

    /// 契约里出现尚未枚举的等级时降级为 `unknown`，而不是让整份 status 解码失败。
    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = PressureLevel(rawValue: raw) ?? .unknown
    }

    var label: String {
        switch self {
        case .normal: return "正常"
        // warning 用「偏高」而不是「紧张」：它是提示不是故障，也不与 critical 共用措辞。
        case .warning: return "偏高"
        case .critical: return "危急"
        case .unknown: return "未知"
        }
    }
}

/// 百分比换算：分母为 0 时返回 0（不是 NaN），并夹到 0–100，与 Rust 侧口径一致。
private func percent(_ part: UInt64, of whole: UInt64) -> Double {
    guard whole > 0 else { return 0 }
    return min(100, max(0, Double(part) / Double(whole) * 100))
}

struct ScanPlan: Decodable {
    let schemaVersion: Int
    let panel: String
    let findings: [Finding]
    let selected: [SelectedItem]
    let skipped: [SkipNote]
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
    let target: String
    let path: String
    let kind: String
    let bytes: UInt64
    let risk: String
    let ageDays: Int?
    let note: String
}

struct SelectedItem: Decodable {
    let findingId: String
    let action: String
    let risk: String
}

struct SkipNote: Decodable {
    let path: String
    let reason: String
}

struct DispatchTrace: Decodable {
    let chosenBy: String
    let panel: String
    let minBytes: UInt64
    let minAgeDays: UInt64
    let reasons: [String]
}

struct ScanStats: Decodable {
    let targetsScanned: UInt64
    let files: UInt64
    let dirs: UInt64
    let bytes: UInt64
    let elapsedMs: UInt64
    let walker: String
    let partial: Bool
    let unreadableDirs: UInt64
    let warnings: [String]
}

/// 面板：CLI 与 FFI 用的是同一组英文 id。
enum RinsePanel: String, CaseIterable, Identifiable {
    case auto
    case quick
    case standard
    case heavy
    case delicate

    var id: String { rawValue }

    var title: String {
        switch self {
        case .auto: return "自动"
        case .quick: return "快洗"
        case .standard: return "标准洗"
        case .heavy: return "强力洗"
        case .delicate: return "轻柔洗"
        }
    }

    var hint: String {
        switch self {
        case .auto: return "由规则按磁盘与内存压力选档"
        case .quick: return "只清缓存与日志，1 MiB 起"
        case .standard: return "安全类型的日常垃圾"
        case .heavy: return "标准洗全部 + 满 30 天的谨慎项"
        case .delicate: return "只碰缓存与日志，逐项确认（M2）"
        }
    }
}

/// FFI 请求体：与 `rinse.h` 里描述的 JSON 一致。
struct ScanRequest: Encodable {
    let home: String
    let panel: String
    let walker: String
    let maxSeconds: Int?

    enum CodingKeys: String, CodingKey {
        case home, panel, walker
        case maxSeconds = "max_seconds"
    }
}
