import Foundation
import RinseContract

/// 单条候选的本地只读元数据抽样器：仅读一层直接子项名称、体积、修改时间与扩展名分布，绝不读取文件内容。
enum ScanFindingMetadataSampler {
    private static let maxChildSamples = 12
    private static let maxExtensionTypes = 8

    static func sample(
        finding: Finding,
        home: String,
        categoryTitle: String
    ) -> ScanSingleFindingPacket {
        let displayPath = DisplayFormat.shortPath(finding.path, home: home)
        let url = URL(fileURLWithPath: finding.path)
        let keys: Set<URLResourceKey> = [
            .isDirectoryKey,
            .fileSizeKey,
            .totalFileAllocatedSizeKey,
            .contentModificationDateKey,
        ]
        let now = Date()
        let rawChildren =
            (try? FileManager.default.contentsOfDirectory(
                at: url,
                includingPropertiesForKeys: Array(keys),
                options: []
            )) ?? []

        var samples: [ScanSingleFindingPacket.ChildSample] = []
        var extCounts: [String: Int] = [:]

        for childURL in rawChildren {
            let values = try? childURL.resourceValues(forKeys: keys)
            let isDir = values?.isDirectory ?? false
            let bytes = UInt64(
                max(0, values?.totalFileAllocatedSize ?? values?.fileSize ?? 0)
            )
            let ageDays: UInt64? = values?.contentModificationDate.map { modified in
                let elapsed = max(0, now.timeIntervalSince(modified))
                return UInt64(elapsed / 86_400)
            }
            if !isDir {
                let ext = childURL.pathExtension.lowercased()
                if !ext.isEmpty {
                    extCounts[ext, default: 0] += 1
                }
            }
            samples.append(
                ScanSingleFindingPacket.ChildSample(
                    name: childURL.lastPathComponent,
                    isDirectory: isDir,
                    bytes: isDir ? 0 : bytes,
                    ageDays: ageDays
                )
            )
        }

        // 优先展示目录与较大文件，同权重按名称稳定排序。
        let orderedSamples = samples.sorted { lhs, rhs in
            if lhs.bytes != rhs.bytes { return lhs.bytes > rhs.bytes }
            if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
            return lhs.name < rhs.name
        }
        let sortedExtensions = extCounts.sorted { lhs, rhs in
            lhs.value != rhs.value ? lhs.value > rhs.value : lhs.key < rhs.key
        }
        var topExtensions: [String: Int] = [:]
        for entry in sortedExtensions.prefix(maxExtensionTypes) {
            topExtensions[entry.key] = entry.value
        }

        return ScanSingleFindingPacket(
            findingID: finding.id,
            displayPath: displayPath,
            category: categoryTitle,
            risk: finding.risk.rawValue,
            bytes: finding.bytes,
            ageDays: finding.ageDays,
            immediateChildCount: rawChildren.count,
            childSamples: Array(orderedSamples.prefix(maxChildSamples)),
            extensionCounts: topExtensions
        )
    }

    private static let maxBreakdownSegments = 3
    private static let breakdownTimeBudgetSeconds: TimeInterval = 0.65
    private static let breakdownNodeBudget = 50_000

    /// 离线计算目录的一层直接子项体积分布（Top 3 + 其余 N 项），带耗时与节点预算上限，取消即停。
    static func directoryBreakdown(at path: String) -> ScanDirectoryBreakdown? {
        let url = URL(fileURLWithPath: path)
        let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
        guard isDir else { return nil }

        let keys: [URLResourceKey] = [
            .isDirectoryKey,
            .isRegularFileKey,
            .fileSizeKey,
            .totalFileAllocatedSizeKey,
        ]
        guard
            let children = try? FileManager.default.contentsOfDirectory(
                at: url,
                includingPropertiesForKeys: keys,
                options: []
            ),
            !children.isEmpty
        else { return nil }

        let deadline = CFAbsoluteTimeGetCurrent() + breakdownTimeBudgetSeconds
        var remainingNodes = breakdownNodeBudget
        var entries: [(name: String, bytes: UInt64)] = []
        entries.reserveCapacity(children.count)

        for childURL in children {
            guard !Task.isCancelled else { return nil }
            let values = try? childURL.resourceValues(forKeys: Set(keys))
            let bytes: UInt64
            if values?.isDirectory == true {
                bytes = subtreeBytes(
                    at: childURL,
                    deadline: deadline,
                    remainingNodes: &remainingNodes
                )
            } else {
                bytes = UInt64(max(0, values?.totalFileAllocatedSize ?? values?.fileSize ?? 0))
            }
            if bytes > 0 {
                entries.append((childURL.lastPathComponent, bytes))
            }
        }

        guard !entries.isEmpty else { return nil }
        entries.sort { lhs, rhs in
            lhs.bytes != rhs.bytes ? lhs.bytes > rhs.bytes : lhs.name < rhs.name
        }

        let totalBytes = entries.reduce(UInt64(0)) { $0 + $1.bytes }
        guard totalBytes > 0 else { return nil }

        var segments: [ScanDirectoryBreakdown.Segment] =
            entries
            .prefix(maxBreakdownSegments)
            .map { entry in
                ScanDirectoryBreakdown.Segment(
                    id: entry.name,
                    name: entry.name,
                    bytes: entry.bytes,
                    share: Double(entry.bytes) / Double(totalBytes),
                    isRemainder: false
                )
            }

        if entries.count > maxBreakdownSegments {
            let rest = entries.dropFirst(maxBreakdownSegments)
            let restBytes = rest.reduce(UInt64(0)) { $0 + $1.bytes }
            if restBytes > 0 {
                segments.append(
                    ScanDirectoryBreakdown.Segment(
                        id: "__remainder__",
                        name: "其余 \(rest.count) 项",
                        bytes: restBytes,
                        share: Double(restBytes) / Double(totalBytes),
                        isRemainder: true
                    )
                )
            }
        }

        return ScanDirectoryBreakdown(
            totalChildCount: children.count,
            totalBytes: totalBytes,
            segments: segments
        )
    }

    private static func subtreeBytes(
        at url: URL,
        deadline: CFAbsoluteTime,
        remainingNodes: inout Int
    ) -> UInt64 {
        guard remainingNodes > 0, CFAbsoluteTimeGetCurrent() < deadline else { return 0 }
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .totalFileAllocatedSizeKey]
        guard
            let enumerator = FileManager.default.enumerator(
                at: url,
                includingPropertiesForKeys: keys,
                options: [.skipsPackageDescendants]
            )
        else { return 0 }

        var total: UInt64 = 0
        for case let fileURL as URL in enumerator {
            guard !Task.isCancelled, remainingNodes > 0 else { break }
            remainingNodes -= 1
            if remainingNodes % 256 == 0, CFAbsoluteTimeGetCurrent() >= deadline {
                break
            }
            let values = try? fileURL.resourceValues(forKeys: Set(keys))
            if values?.isRegularFile == true {
                total += UInt64(max(0, values?.totalFileAllocatedSize ?? values?.fileSize ?? 0))
            }
        }
        return total
    }
}

/// 单个目录的一层直接子项体积构成（供单项检视栏渲染分段比例条与 Top 3 图例）。
struct ScanDirectoryBreakdown: Equatable, Sendable {
    struct Segment: Identifiable, Equatable, Sendable {
        let id: String
        let name: String
        let bytes: UInt64
        let share: Double
        let isRemainder: Bool
    }

    let totalChildCount: Int
    let totalBytes: UInt64
    let segments: [Segment]
}
