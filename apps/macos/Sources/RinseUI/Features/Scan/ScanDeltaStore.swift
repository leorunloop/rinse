import Foundation
import RinseContract

/// 单条扫描发现相较上一次扫描的显著变化。
enum ScanFindingDelta: Equatable, Sendable {
    /// 上一次扫描不存在且本次体积达到显著阈值的新增项。
    case added(bytes: UInt64)
    /// 上一次扫描已存在且本次显著增长的条目。
    case grew(deltaBytes: UInt64)

    var badgeText: String {
        switch self {
        case .added: "新增"
        case .grew(let deltaBytes): "+\(DisplayFormat.byteCount(deltaBytes))"
        }
    }

    var deltaBytesValue: UInt64 {
        switch self {
        case .added(let bytes): bytes
        case .grew(let deltaBytes): deltaBytes
        }
    }

    var detailSentence: String {
        switch self {
        case .added(let bytes):
            "较上次扫描新增 \(DisplayFormat.byteCount(bytes))"
        case .grew(let deltaBytes):
            "较上次扫描增长 +\(DisplayFormat.byteCount(deltaBytes))"
        }
    }
}

/// 一次扫描与历史基准对账后的增量快照。
struct ScanDeltaSnapshot: Equatable, Sendable {
    let previousGeneratedAtUnix: UInt64
    let deltasByFindingID: [String: ScanFindingDelta]

    var notableGrowthCount: Int {
        deltasByFindingID.count
    }

    var totalGrowthBytes: UInt64 {
        deltasByFindingID.values.reduce(UInt64(0)) { partial, delta in
            partial.saturatingAdding(delta.deltaBytesValue)
        }
    }
}

/// 清理页跨次扫描增量快照持久化：原子保存最近两次扫描基准，切页或重启后增量标注不丢失。
enum ScanDeltaStore {
    /// 显著绝对增长阈值（200 MB）。
    private static let absoluteGrowthThresholdBytes: UInt64 = 200_000_000
    /// 显著相对增长下限（50 MB 且增幅 >= 30%）。
    private static let relativeGrowthMinBytes: UInt64 = 50_000_000
    private static let relativeGrowthRatio = 0.30
    /// 新增项显著体积阈值（50 MB）。
    private static let addedMinBytes: UInt64 = 50_000_000

    private struct Baseline: Codable, Equatable {
        let generatedAtUnix: UInt64
        let bytesByPath: [String: UInt64]
    }

    private struct StoredHistory: Codable, Equatable {
        var current: Baseline?
        var previous: Baseline?
    }

    /// 对账当前扫描与本地历史基准：若是新扫描则滚动更新基准，若为同一扫描则稳定复算。
    static func reconcile(
        scan: CompletedScan,
        storeURL: URL? = defaultStoreURL
    ) -> ScanDeltaSnapshot? {
        let timestamp = scan.plan.generatedAtUnix
        guard timestamp > 0 else { return nil }

        let currentBaseline = makeBaseline(from: scan)
        var history = loadHistory(from: storeURL)

        if history.current?.generatedAtUnix != timestamp {
            if let existingCurrent = history.current {
                history.previous = existingCurrent
            }
            history.current = currentBaseline
            saveHistory(history, to: storeURL)
        }

        guard let previous = history.previous else { return nil }
        let deltas = computeDeltas(findings: scan.plan.findings, previous: previous)
        guard !deltas.isEmpty else { return nil }
        return ScanDeltaSnapshot(
            previousGeneratedAtUnix: previous.generatedAtUnix,
            deltasByFindingID: deltas
        )
    }

    private static func makeBaseline(from scan: CompletedScan) -> Baseline {
        var bytesByPath: [String: UInt64] = [:]
        bytesByPath.reserveCapacity(scan.plan.findings.count)
        for finding in scan.plan.findings {
            bytesByPath[finding.path] = finding.bytes
        }
        return Baseline(
            generatedAtUnix: scan.plan.generatedAtUnix,
            bytesByPath: bytesByPath
        )
    }

    private static func computeDeltas(
        findings: [Finding],
        previous: Baseline
    ) -> [String: ScanFindingDelta] {
        var result: [String: ScanFindingDelta] = [:]
        for finding in findings {
            if let oldBytes = previous.bytesByPath[finding.path] {
                guard finding.bytes > oldBytes else { continue }
                let growth = finding.bytes - oldBytes
                let meetsAbsolute = growth >= absoluteGrowthThresholdBytes
                let meetsRelative =
                    growth >= relativeGrowthMinBytes
                    && oldBytes > 0
                    && Double(growth) / Double(oldBytes) >= relativeGrowthRatio
                if meetsAbsolute || meetsRelative {
                    result[finding.id] = .grew(deltaBytes: growth)
                }
            } else if finding.bytes >= addedMinBytes {
                result[finding.id] = .added(bytes: finding.bytes)
            }
        }
        return result
    }

    private static var defaultStoreURL: URL? {
        guard
            let appSupport = FileManager.default.urls(
                for: .applicationSupportDirectory,
                in: .userDomainMask
            ).first
        else {
            return nil
        }
        return
            appSupport
            .appendingPathComponent("Rinse", isDirectory: true)
            .appendingPathComponent("scan-delta-baseline.json")
    }

    private static func loadHistory(from url: URL?) -> StoredHistory {
        guard let url,
            let data = try? Data(contentsOf: url),
            let decoded = try? JSONDecoder().decode(StoredHistory.self, from: data)
        else {
            return StoredHistory(current: nil, previous: nil)
        }
        return decoded
    }

    private static func saveHistory(_ history: StoredHistory, to url: URL?) {
        guard let url else { return }
        let dir = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(history) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
