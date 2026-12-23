import Foundation
import RinseContract

extension SpaceAIController {
    private static let duplicateBatchGroupSize = 10
    private static let maxDuplicateGroupsPerRun = 20

    /// 读取指定重复组的缓存裁决。
    package func duplicateVerdict(for groupID: String) -> SpaceDuplicateGroupVerdict? {
        duplicateVerdicts[groupID]
    }

    /// 批量判别当前重复文件列表按可释放空间降序的前 20 组（自动按 10 组/批执行）。
    package func analyzeTopDuplicateGroups(
        groups: [SpaceDuplicateGroup],
        advisor: AdvisorViewModel,
        excludedPaths: [String],
        home: String
    ) {
        if isAnalyzingDuplicates {
            cancelActiveAnalysis()
            showToast(tone: .neutral, message: "已取消重复文件 AI 判别。")
            return
        }
        let targets = Array(
            groups
                .sorted { $0.reclaimableBytes > $1.reclaimableBytes }
                .prefix(Self.maxDuplicateGroupsPerRun)
        )
        guard !targets.isEmpty else { return }

        let chunks = stride(from: 0, to: targets.count, by: Self.duplicateBatchGroupSize).map {
            Array(targets[$0..<min($0 + Self.duplicateBatchGroupSize, targets.count)])
        }

        analysisGeneration += 1
        let generation = analysisGeneration
        analysisTask?.cancel()
        analyzingDuplicateGroupID = nil
        isAnalyzingDuplicates = true
        duplicateAnalyzingHint = "0/\(targets.count) 组"

        analysisTask = Task { [weak self] in
            guard let self else { return }
            var completed = 0
            for chunk in chunks {
                guard self.isCurrent(generation) else { return }
                let packet = self.buildDuplicatePacket(
                    groups: chunk,
                    excludedPaths: excludedPaths,
                    home: home
                )
                do {
                    let verdicts = try await advisor.analyzeDuplicates(packet: packet)
                    guard self.isCurrent(generation) else { return }
                    for item in verdicts {
                        self.duplicateVerdicts[item.groupID] = item
                    }
                    completed += chunk.count
                    self.duplicateAnalyzingHint = "\(min(completed, targets.count))/\(targets.count) 组"
                } catch is CancellationError {
                    self.clearDuplicateRunningState(generation)
                    return
                } catch {
                    guard self.isCurrent(generation) else { return }
                    self.clearDuplicateRunningState(generation)
                    self.showToast(
                        tone: .danger,
                        message: "重复文件判别失败：\(error.localizedDescription)"
                    )
                    return
                }
            }
            guard self.isCurrent(generation) else { return }
            self.clearDuplicateRunningState(generation)
        }
    }

    /// 针对单个重复文件组执行按组 AI 判别。
    package func analyzeSingleDuplicateGroup(
        _ group: SpaceDuplicateGroup,
        advisor: AdvisorViewModel,
        excludedPaths: [String],
        home: String
    ) {
        analysisGeneration += 1
        let generation = analysisGeneration
        analysisTask?.cancel()
        isAnalyzingDuplicates = false
        duplicateAnalyzingHint = nil
        analyzingDuplicateGroupID = group.id

        let packet = buildDuplicatePacket(
            groups: [group],
            excludedPaths: excludedPaths,
            home: home
        )
        analysisTask = Task { [weak self] in
            guard let self else { return }
            do {
                let verdicts = try await advisor.analyzeDuplicates(packet: packet)
                guard self.isCurrent(generation) else { return }
                for item in verdicts {
                    self.duplicateVerdicts[item.groupID] = item
                }
                self.analyzingDuplicateGroupID = nil
            } catch is CancellationError {
                self.clearDuplicateRunningState(generation)
            } catch {
                guard self.isCurrent(generation) else { return }
                self.analyzingDuplicateGroupID = nil
                self.showToast(
                    tone: .danger,
                    message: "该组判别失败：\(error.localizedDescription)"
                )
            }
        }
    }

    /// 按组级 AI 建议暂存推荐删除的副本（严格遵守每组至少保留 1 份的安全约束）。
    package func stageDuplicateRecommendations(
        for group: SpaceDuplicateGroup,
        verdict: SpaceDuplicateGroupVerdict,
        in space: SpaceViewModel
    ) {
        let targetIDs = Set(verdict.recommendedDeleteEntryIDs)
        var added = 0
        for entry in group.entries where targetIDs.contains(entry.id) {
            guard space.canStage(entry),
                space.stagedEntries[entry.id] == nil,
                !space.isLockedAsLastDuplicateCopy(entry, in: group)
            else { continue }
            space.toggleStage(entry)
            added += 1
        }
        if added > 0 {
            showToast(tone: .success, message: "已按 AI 建议选中 \(added) 份副本，每组至少保留 1 份。")
        } else {
            showToast(tone: .neutral, message: "没有更多可安全选中的副本（或已选中 / 需保留最后 1 份）。")
        }
    }

    private func buildDuplicatePacket(
        groups: [SpaceDuplicateGroup],
        excludedPaths: [String],
        home: String
    ) -> SpaceDuplicateAnalysisPacket {
        let nowUnix = UInt64(Date().timeIntervalSince1970)
        let mapped = groups.map { group in
            let entries = group.entries.prefix(12).map { entry in
                let days: UInt64? =
                    if entry.modifiedUnix > 0, entry.modifiedUnix <= nowUnix {
                        (nowUnix - entry.modifiedUnix) / 86_400
                    } else {
                        nil
                    }
                return SpaceDuplicateGroupInput.EntryDigest(
                    entryID: entry.id,
                    displayPath: DisplayFormat.abbreviatedHomePath(entry.path, home: home),
                    modifiedDaysAgo: days,
                    isProtected: entry.protected,
                    isDataless: entry.tags.contains(.dataless)
                )
            }
            return SpaceDuplicateGroupInput(
                groupID: group.id,
                logicalBytes: group.logicalBytes,
                reclaimableBytes: group.reclaimableBytes,
                entries: entries
            )
        }
        let maskedExclusions = excludedPaths.map {
            DisplayFormat.abbreviatedHomePath($0, home: home)
        }
        return SpaceDuplicateAnalysisPacket(
            excludedPaths: maskedExclusions,
            groups: mapped
        )
    }

    private func clearDuplicateRunningState(_ generation: Int) {
        guard generation == analysisGeneration else { return }
        isAnalyzingDuplicates = false
        analyzingDuplicateGroupID = nil
        duplicateAnalyzingHint = nil
    }
}
