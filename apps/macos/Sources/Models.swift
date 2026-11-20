import Foundation

// 与 `rinse-core` 的 JSON 契约（schema_version = 1）一一对应。
// 解码时用 `.convertFromSnakeCase`，所以这里只写驼峰字段名；新增字段保持可选即可前向兼容。

struct StatusReport: Decodable {
    let schemaVersion: Int
    let home: String
    let disk: DiskStat
    let memory: MemoryStat
    let fullDiskAccess: String
}

struct DiskStat: Decodable {
    let totalBytes: UInt64
    let freeBytes: UInt64
    let volume: String

    var freePercent: Double {
        totalBytes == 0 ? 0 : Double(freeBytes) / Double(totalBytes) * 100
    }
}

struct MemoryStat: Decodable {
    let totalBytes: UInt64
    let freePercent: Double
    let swapTotalBytes: UInt64
    let swapUsedBytes: UInt64
    let pressure: String

    var swapUsedPercent: Double {
        swapTotalBytes == 0 ? 0 : Double(swapUsedBytes) / Double(swapTotalBytes) * 100
    }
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