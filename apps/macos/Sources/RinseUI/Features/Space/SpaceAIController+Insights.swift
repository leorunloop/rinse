import Foundation
import RinseContract

/// 顶部 AI 清理方案汇总桶：把同类「建议删除」条目聚合成一条可一键暂存的建议。
package struct SpaceActionPlanGroup: Identifiable, Equatable, Sendable {
    /// 聚合桶唯一标识（直接复用分类名）。
    package var id: String { title }
    /// 分类名称（如「旧版本」「旧安装包」「缓存与更新包」「构建产物」）。
    package let title: String
    /// 该桶内尚未暂存或全部属于建议删除的条目 ID。
    package let entryIDs: [UInt32]
    /// 该桶内条目物理占用总字节数。
    package let totalBytes: UInt64
}

extension SpaceAIController {
    private static let maxPlanGroups = 4

    /// 把当前视图中所有「建议删除」裁决按问题分类聚合，按可释放空间降序返回前若干桶。
    package func actionPlanGroups(in space: SpaceViewModel) -> [SpaceActionPlanGroup] {
        let map = verdicts(for: space)
        var buckets: [String: (ids: [UInt32], bytes: UInt64)] = [:]
        for entry in space.entries {
            guard let item = map[entry.id],
                item.verdict == .delete,
                space.canStage(entry)
            else { continue }
            let rawTitle = item.category?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let title = rawTitle.isEmpty ? "可清理项" : rawTitle
            var bucket = buckets[title] ?? (ids: [], bytes: 0)
            bucket.ids.append(entry.id)
            bucket.bytes += entry.allocBytes
            buckets[title] = bucket
        }
        return
            buckets
            .map { title, value in
                SpaceActionPlanGroup(title: title, entryIDs: value.ids, totalBytes: value.bytes)
            }
            .sorted { $0.totalBytes > $1.totalBytes }
            .prefix(Self.maxPlanGroups)
            .map { $0 }
    }

    /// 一键暂存某个分类桶内的全部可暂存条目。
    package func stageGroup(_ group: SpaceActionPlanGroup, in space: SpaceViewModel) {
        let targetIDs = Set(group.entryIDs)
        var added = 0
        for entry in space.entries {
            guard targetIDs.contains(entry.id),
                space.canStage(entry),
                space.stagedEntries[entry.id] == nil
            else { continue }
            space.toggleStage(entry)
            added += 1
        }
        if added > 0 {
            showToast(
                tone: .success,
                message: "已选中「\(group.title)」\(added) 项（\(DisplayFormat.byteCount(group.totalBytes))）。"
            )
        } else {
            showToast(tone: .neutral, message: "「\(group.title)」中的可删项均已在待清理清单中。")
        }
    }

    /// 识别当前列表里的同系列多版本条目（如 `Rinse-0.1.16..0.1.20.dmg`、`chrome-headless-shell`），
    /// 返回 `entryID -> siblingNote` 提示，帮助模型和离线规则直接判断「留新删旧」。
    static func buildSiblingNotes(for entries: [SpaceEntry]) -> [UInt32: String] {
        var clusters: [String: [SpaceEntry]] = [:]
        for entry in entries {
            guard !entry.protected else { continue }
            let key = siblingClusterKey(for: entry)
            clusters[key, default: []].append(entry)
        }

        var notes: [UInt32: String] = [:]
        for (_, group) in clusters where group.count >= 2 {
            let sorted = group.sorted { lhs, rhs in
                if lhs.modifiedUnix != rhs.modifiedUnix {
                    return lhs.modifiedUnix > rhs.modifiedUnix
                }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedDescending
            }
            guard let newest = sorted.first else { continue }
            for (index, entry) in sorted.enumerated() {
                if index == 0 {
                    notes[entry.id] = "同系列共 \(group.count) 份，按时间/名称此项最新。"
                } else {
                    notes[entry.id] =
                        "非最新：同系列共 \(group.count) 份，最新为 \(newest.name)，可优先清理旧版。"
                }
            }
        }
        return notes
    }

    private static func siblingClusterKey(for entry: SpaceEntry) -> String {
        let lowerName = entry.name.lowercased()
        let parent = (entry.path as NSString).deletingLastPathComponent.lowercased()
        // 剥离版本号、平台架构后缀与日期数字，使 `Rinse-0.1.16-macos-arm64.dmg` 归一到同一系列键。
        let stem = (lowerName as NSString).deletingPathExtension
        let ext = (lowerName as NSString).pathExtension
        let normalized = stem.replacingOccurrences(
            of: #"[0-9]+(\.[0-9]+)*"#,
            with: "#",
            options: .regularExpression
        )
        // 对于类似 `~/.cache/hyperframes/.../chrome-headless-shell` 的多层缓存同名二进制，按祖父缓存目录聚类。
        if lowerName.contains("chrome-headless-shell") || parent.contains("/.cache/") {
            let grandParent = ((parent as NSString).deletingLastPathComponent as NSString)
                .deletingLastPathComponent
            return "cache::\(grandParent)::\(lowerName)"
        }
        return "\(parent)::\(normalized)::\(ext)"
    }
}
