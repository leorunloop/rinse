import Foundation
import Observation
import RinseContract

/// 空间 AI 判别筛选档位。
package enum SpaceVerdictFilter: String, CaseIterable, Equatable, Sendable {
    case all
    case delete
    case review
    case keep
}

/// 当前视图的 AI 判别汇总统计。
package struct SpaceVerdictCounts: Equatable, Sendable {
    package let totalAnalyzed: Int
    package let deleteCount: Int
    package let deleteBytes: UInt64
    package let reviewCount: Int
    package let keepCount: Int
}

/// 空间透视内嵌的 AI 判别协调器：负责采证打包、会话内缓存、筛选、批量暂存与轻提示。
@MainActor
@Observable
package final class SpaceAIController {
    private static let batchSize = 25
    private static let maxConcurrency = 2
    private static let maxDrilledDirectories = 20
    private static let topChildrenLimit: UInt32 = 6

    /// 按 `sessionID::mode::directoryID` 缓存的裁决表，切目录再退回可秒现。
    package private(set) var verdictsByScope: [String: [UInt32: SpaceEntryVerdict]] = [:]
    /// 当前会话的重复文件组级裁决缓存（键为 `groupID`）。
    package var duplicateVerdicts: [String: SpaceDuplicateGroupVerdict] = [:]
    /// 是否正在批量分析重复文件组。
    package var isAnalyzingDuplicates = false
    /// 当前正在单独判别的重复文件组 ID。
    package var analyzingDuplicateGroupID: String?
    /// 重复文件批量分析进度提示。
    package var duplicateAnalyzingHint: String?
    /// 当前列表筛选档位。
    package var filter: SpaceVerdictFilter = .all
    /// 是否正在执行当前列表批量判别。
    package private(set) var isAnalyzingBatch = false
    /// 当前正在单独深度解读的条目 ID。
    package private(set) var analyzingEntryID: UInt32?
    /// 批量分析中的轻量状态说明。
    package private(set) var analyzingHint: String?
    /// 空间页 AI 操作统一悬浮轻提示。
    var activeToast: FloatingToastItem?

    @ObservationIgnored var analysisTask: Task<Void, Never>?
    @ObservationIgnored var analysisGeneration = 0

    package init() {}

    /// 计算当前空间视图的缓存键。
    package func scopeKey(for space: SpaceViewModel) -> String {
        let session = space.activeSessionID ?? "none"
        let dirID = space.isDirectoryMode ? (space.currentDirectoryNodeID ?? 0) : 0
        return "\(session)::\(space.mode.title)::\(dirID)"
    }

    /// 读取当前视图已缓存的全部裁决。
    package func verdicts(for space: SpaceViewModel) -> [UInt32: SpaceEntryVerdict] {
        verdictsByScope[scopeKey(for: space)] ?? [:]
    }

    /// 读取指定条目的裁决。
    package func verdict(for entryID: UInt32, in space: SpaceViewModel) -> SpaceEntryVerdict? {
        verdicts(for: space)[entryID]
    }

    /// 当前视图是否已有至少一条裁决结果。
    package func hasVerdicts(in space: SpaceViewModel) -> Bool {
        !verdicts(for: space).isEmpty
    }

    /// 按当前筛选档位过滤列表项。
    package func filteredEntries(in space: SpaceViewModel) -> [SpaceEntry] {
        guard filter != .all else { return space.entries }
        let map = verdicts(for: space)
        return space.entries.filter { entry in
            guard let verdict = map[entry.id] else { return false }
            switch filter {
            case .all: return true
            case .delete: return verdict.verdict == .delete
            case .review: return verdict.verdict == .review
            case .keep: return verdict.verdict == .keep
            }
        }
    }

    /// 汇总当前列表中已判别条目的数量与建议删除总字节数。
    package func counts(in space: SpaceViewModel) -> SpaceVerdictCounts {
        let map = verdicts(for: space)
        var deleteCount = 0
        var deleteBytes: UInt64 = 0
        var reviewCount = 0
        var keepCount = 0
        for entry in space.entries {
            guard let item = map[entry.id] else { continue }
            switch item.verdict {
            case .delete:
                deleteCount += 1
                deleteBytes += entry.allocBytes
            case .review:
                reviewCount += 1
            case .keep:
                keepCount += 1
            }
        }
        return SpaceVerdictCounts(
            totalAnalyzed: deleteCount + reviewCount + keepCount,
            deleteCount: deleteCount,
            deleteBytes: deleteBytes,
            reviewCount: reviewCount,
            keepCount: keepCount
        )
    }

    /// 批量判别当前列表全部条目：自动按 25 项/批、最多 2 路并发执行并逐批实时上屏。
    package func analyzeCurrentList(
        space: SpaceViewModel,
        advisor: AdvisorViewModel,
        excludedPaths: [String],
        installedAppNames: [String],
        home: String
    ) {
        if isAnalyzingBatch {
            let done = counts(in: space).totalAnalyzed
            let total = space.entries.count
            cancelActiveAnalysis()
            let msg = done > 0 ? "已取消，已保留 \(done)/\(total) 项判别结果。" : "已取消空间 AI 判别。"
            showToast(tone: .neutral, message: msg)
            return
        }
        let allSorted = space.entries.sorted { $0.allocBytes > $1.allocBytes }
        guard !allSorted.isEmpty else { return }

        let key = scopeKey(for: space)
        let chunks = stride(from: 0, to: allSorted.count, by: Self.batchSize).map { start in
            Array(allSorted[start..<min(start + Self.batchSize, allSorted.count)])
        }
        let totalCount = allSorted.count
        let drillIDs = Set(
            allSorted
                .filter { $0.kind == .dir && !$0.protected }
                .prefix(Self.maxDrilledDirectories)
                .map(\.id)
        )

        analysisGeneration += 1
        let generation = analysisGeneration
        analysisTask?.cancel()
        analyzingEntryID = nil
        isAnalyzingBatch = true
        analyzingHint = "0/\(totalCount)"

        analysisTask = Task { [weak self] in
            guard let self else { return }
            await self.runChunkedAnalysis(
                chunks: chunks,
                drillIDs: drillIDs,
                totalCount: totalCount,
                scopeKey: key,
                generation: generation,
                space: space,
                advisor: advisor,
                excludedPaths: excludedPaths,
                installedAppNames: installedAppNames,
                home: home
            )
        }
    }

    private func runChunkedAnalysis(
        chunks: [[SpaceEntry]],
        drillIDs: Set<UInt32>,
        totalCount: Int,
        scopeKey: String,
        generation: Int,
        space: SpaceViewModel,
        advisor: AdvisorViewModel,
        excludedPaths: [String],
        installedAppNames: [String],
        home: String
    ) async {
        var packets: [SpaceAnalysisPacket] = []
        for chunk in chunks {
            guard isCurrent(generation) else { return }
            let packet = await buildPacket(
                candidates: chunk,
                drillIDs: drillIDs,
                space: space,
                excludedPaths: excludedPaths,
                installedAppNames: installedAppNames,
                home: home
            )
            packets.append(packet)
        }
        guard isCurrent(generation) else { return }

        var finishedItems = 0
        var failedBatches = 0
        var lastError: String?

        await withTaskGroup(of: Result<[SpaceEntryVerdict], Error>.self) { group in
            var nextIndex = 0
            while nextIndex < min(Self.maxConcurrency, packets.count) {
                let packet = packets[nextIndex]
                nextIndex += 1
                group.addTask {
                    do {
                        return .success(try await advisor.analyzeSpace(packet: packet))
                    } catch {
                        return .failure(error)
                    }
                }
            }

            while let outcome = await group.next() {
                guard isCurrent(generation) else {
                    group.cancelAll()
                    return
                }
                switch outcome {
                case .success(let items):
                    var merged = verdictsByScope[scopeKey] ?? [:]
                    for item in items { merged[item.entryID] = item }
                    verdictsByScope[scopeKey] = merged
                    finishedItems += items.count
                case .failure(let error):
                    if error is CancellationError {
                        group.cancelAll()
                        clearRunningStateIfCurrent(generation)
                        return
                    }
                    failedBatches += 1
                    lastError = error.localizedDescription
                }
                analyzingHint = "\(min(finishedItems, totalCount))/\(totalCount)"

                if nextIndex < packets.count {
                    let packet = packets[nextIndex]
                    nextIndex += 1
                    group.addTask {
                        do {
                            return .success(try await advisor.analyzeSpace(packet: packet))
                        } catch {
                            return .failure(error)
                        }
                    }
                }
            }
        }

        guard isCurrent(generation) else { return }
        isAnalyzingBatch = false
        analyzingHint = nil
        if failedBatches > 0 {
            let detail = lastError ?? "请求失败"
            showToast(
                tone: .danger,
                message: "有 \(failedBatches) 批分析失败（已完成 \(finishedItems)/\(totalCount)）：\(detail)"
            )
        }
    }

    /// 针对右侧检查器当前选中的单条文件或目录执行深度判别。
    package func analyzeSingleEntry(
        _ entry: SpaceEntry,
        space: SpaceViewModel,
        advisor: AdvisorViewModel,
        excludedPaths: [String],
        installedAppNames: [String],
        home: String
    ) {
        let key = scopeKey(for: space)
        analysisGeneration += 1
        let generation = analysisGeneration
        analysisTask?.cancel()
        isAnalyzingBatch = false
        analyzingHint = nil
        analyzingEntryID = entry.id

        analysisTask = Task { [weak self] in
            guard let self else { return }
            let drillIDs: Set<UInt32> = (entry.kind == .dir && !entry.protected) ? [entry.id] : []
            let packet = await self.buildPacket(
                candidates: [entry],
                drillIDs: drillIDs,
                space: space,
                excludedPaths: excludedPaths,
                installedAppNames: installedAppNames,
                home: home
            )
            guard self.isCurrent(generation) else { return }
            do {
                let results = try await advisor.analyzeSpace(packet: packet)
                guard self.isCurrent(generation) else { return }
                var merged = self.verdictsByScope[key] ?? [:]
                for item in results {
                    merged[item.entryID] = item
                }
                self.verdictsByScope[key] = merged
                self.analyzingEntryID = nil
            } catch is CancellationError {
                self.clearRunningStateIfCurrent(generation)
            } catch {
                guard self.isCurrent(generation) else { return }
                self.analyzingEntryID = nil
                self.showToast(tone: .danger, message: "单条判别失败：\(error.localizedDescription)")
            }
        }
    }

    /// 将当前视图内所有「建议删除」且允许暂存的条目加入既有暂存篮。
    package func stageRecommendedDeletions(in space: SpaceViewModel) {
        let map = verdicts(for: space)
        var added = 0
        for entry in space.entries {
            guard let item = map[entry.id],
                item.verdict == .delete,
                space.canStage(entry),
                space.stagedEntries[entry.id] == nil
            else { continue }
            space.toggleStage(entry)
            added += 1
        }
        if added > 0 {
            showToast(tone: .success, message: "已选中 \(added) 项建议删除内容，确认后移入废纸篓。")
        } else {
            showToast(tone: .neutral, message: "所有建议删除项均已在待清理清单中。")
        }
    }

    /// 切换目录或视角时重置筛选并取消旧视图在途分析（保留既有缓存）。
    package func onViewChanged() {
        filter = .all
        cancelActiveAnalysis()
    }

    /// 新扫描或释放会话时清空整张缓存。
    package func clearSessionCache() {
        filter = .all
        cancelActiveAnalysis()
        verdictsByScope = [:]
        duplicateVerdicts = [:]
        activeToast = nil
    }

    /// 取消当前正在进行的批量或单条分析。
    package func cancelActiveAnalysis() {
        analysisGeneration += 1
        analysisTask?.cancel()
        analysisTask = nil
        isAnalyzingBatch = false
        isAnalyzingDuplicates = false
        analyzingEntryID = nil
        analyzingDuplicateGroupID = nil
        analyzingHint = nil
        duplicateAnalyzingHint = nil
    }

    /// 关闭当前轻提示。
    func dismissToast() {
        activeToast = nil
    }

    // MARK: 上下文打包

    private func buildPacket(
        candidates: [SpaceEntry],
        drillIDs: Set<UInt32>,
        space: SpaceViewModel,
        excludedPaths: [String],
        installedAppNames: [String],
        home: String
    ) async -> SpaceAnalysisPacket {
        let nowUnix = UInt64(Date().timeIntervalSince1970)
        var childrenMap: [UInt32: [SpaceAnalysisItemInput.ChildDigest]] = [:]
        for entry in candidates where drillIDs.contains(entry.id) {
            let children = await space.inspectorTopChildren(for: entry.id, limit: Self.topChildrenLimit)
            childrenMap[entry.id] = children.map { child in
                SpaceAnalysisItemInput.ChildDigest(
                    name: child.name,
                    kind: child.kind == .dir ? "dir" : "file",
                    allocBytes: child.allocBytes
                )
            }
        }

        let siblingNotes = Self.buildSiblingNotes(for: space.entries)
        let items: [SpaceAnalysisItemInput] = candidates.map { entry in
            let displayPath = DisplayFormat.abbreviatedHomePath(entry.path, home: home)
            let days: UInt64? =
                if entry.modifiedUnix > 0, entry.modifiedUnix <= nowUnix {
                    (nowUnix - entry.modifiedUnix) / 86_400
                } else {
                    nil
                }
            return SpaceAnalysisItemInput(
                entryID: entry.id,
                displayPath: displayPath,
                kind: entry.kind == .dir ? "dir" : "file",
                allocBytes: entry.allocBytes,
                itemCount: entry.itemCount,
                modifiedDaysAgo: days,
                tags: Self.rawTagNames(entry.tags),
                isProtected: entry.protected,
                protectedReason: entry.protectedReason,
                topChildren: childrenMap[entry.id] ?? [],
                siblingNote: siblingNotes[entry.id]
            )
        }

        let viewTitle: String =
            if space.isDirectoryMode, let lastPath = space.breadcrumbs.last?.path {
                DisplayFormat.abbreviatedHomePath(lastPath, home: home)
            } else {
                space.mode.title
            }
        let analyzedBytes = candidates.reduce(UInt64(0)) { $0 + $1.allocBytes }
        let coverage =
            space.totalAllocBytes > 0
            ? min(100, Double(analyzedBytes) / Double(space.totalAllocBytes) * 100)
            : 100

        let needsAppNames =
            viewTitle.contains("/Library")
            || viewTitle.contains("/Downloads")
            || items.contains { item in
                let lower = item.displayPath.lowercased()
                return lower.contains("/library/")
                    || lower.contains("/downloads/")
                    || item.tags.contains("installerArchive")
                    || lower.hasSuffix(".dmg")
                    || lower.hasSuffix(".pkg")
                    || lower.hasSuffix(".xip")
            }
        let appNames = needsAppNames ? Array(installedAppNames.prefix(120)) : []
        let maskedExclusions = excludedPaths.map { DisplayFormat.abbreviatedHomePath($0, home: home) }

        return SpaceAnalysisPacket(
            viewTitle: viewTitle,
            totalViewBytes: space.totalAllocBytes,
            analyzedCoveragePercent: coverage,
            installedAppNames: appNames,
            excludedPaths: maskedExclusions,
            items: items
        )
    }

    private static func rawTagNames(_ tags: SpaceTagFlags) -> [String] {
        var result: [String] = []
        if tags.contains(.buildArtifact) { result.append("buildArtifact") }
        if tags.contains(.installerArchive) { result.append("installerArchive") }
        if tags.contains(.mediaProject) { result.append("mediaProject") }
        if tags.contains(.modelImage) { result.append("modelImage") }
        if tags.contains(.dataless) { result.append("dataless") }
        if tags.contains(.protected) { result.append("protected") }
        return result
    }

    func isCurrent(_ generation: Int) -> Bool {
        generation == analysisGeneration && !Task.isCancelled
    }

    private func clearRunningStateIfCurrent(_ generation: Int) {
        guard generation == analysisGeneration else { return }
        isAnalyzingBatch = false
        analyzingEntryID = nil
        analyzingHint = nil
    }

    func showToast(tone: FloatingToastTone, message: String) {
        let duration: Double? = tone == .danger ? nil : 4.0
        activeToast = FloatingToastItem(
            id: UUID().uuidString,
            tone: tone,
            message: message,
            autoDismissSeconds: duration
        )
    }
}
