import Foundation
import RinseContract

extension SpaceViewModel {
    /// 查重门槛选项。
    package static let duplicateThresholds: [(value: UInt64, label: String)] = [
        (1_000_000, "1 MB"),
        (10_000_000, "10 MB"),
        (100_000_000, "100 MB"),
    ]

    /// 当前阶段标题。
    package var duplicateStageTitle: String {
        guard let stage = duplicateSnapshot?.progress.stage else { return "准备查重" }
        switch stage {
        case .groupingBySize: return "按体积筛选候选"
        case .partialHashing: return "快速头尾采样比对"
        case .fullHashing: return "全量内容校验"
        case .finished: return "查重完成"
        case .unknown: return "正在查重"
        }
    }

    /// 当前是否应显示查重进度。
    package var isDuplicateScanning: Bool {
        duplicateSnapshot?.status == .scanning
    }

    /// 切换查重门槛并重新查找。
    package func selectDuplicateMinBytes(_ bytes: UInt64) async {
        guard duplicateMinBytes != bytes else { return }
        duplicateMinBytes = bytes
        await restartDuplicates()
    }

    /// 切换到重复文件视角时按需启动；已完成的结果直接复用。
    package func ensureDuplicates() async {
        guard activeSessionID != nil else { return }
        if let status = duplicateSnapshot?.status, status == .completed || status == .scanning {
            return
        }
        await restartDuplicates()
    }

    /// 重新查找：丢弃旧结果，按当前门槛再跑一次。
    package func recheckDuplicates() async {
        await restartDuplicates()
    }

    /// 取消当前查重任务。
    package func cancelDuplicates() async {
        duplicateGeneration &+= 1
        duplicateTask?.cancel()
        duplicateTask = nil
        guard let sessionID = activeSessionID else { return }
        if let snapshot = try? await engine.cancelSpaceDuplicates(sessionId: sessionID) {
            duplicateSnapshot = snapshot
        }
    }

    /// 主扫描重置时清空查重状态；旧轮询由代次自动失效。
    package func resetDuplicateState() {
        duplicateGeneration &+= 1
        duplicateTask?.cancel()
        duplicateTask = nil
        duplicateSnapshot = nil
    }

    /// 清理成功后向 Rust 取一次已剪枝的重复组，不重新哈希。
    package func refreshDuplicatesAfterApply() async {
        guard duplicateSnapshot?.page != nil, let sessionID = activeSessionID else { return }
        if let snapshot = try? await engine.pollSpaceDuplicates(sessionId: sessionID) {
            guard sessionID == activeSessionID else { return }
            duplicateSnapshot = snapshot
        }
    }

    /// 该副本是否是组内最后一份未被暂存覆盖的文件。
    package func isLockedAsLastDuplicateCopy(
        _ entry: SpaceEntry,
        in group: SpaceDuplicateGroup
    ) -> Bool {
        guard !isCoveredByStaging(entry.path) else { return false }
        let uncovered = group.entries.filter { !isCoveredByStaging($0.path) }
        return uncovered.count <= 1
    }

    /// 找到包含该副本的重复组。
    package func duplicateGroup(containing entry: SpaceEntry) -> SpaceDuplicateGroup? {
        duplicateSnapshot?.page?.groups.first { group in
            group.entries.contains { $0.id == entry.id }
        }
    }

    private func isCoveredByStaging(_ path: String) -> Bool {
        stagedEntries.values.contains { staged in
            path == staged.path || path.hasPrefix(staged.path + "/")
        }
    }

    private func restartDuplicates() async {
        duplicateGeneration &+= 1
        let generation = duplicateGeneration
        duplicateTask?.cancel()
        duplicateTask = nil
        guard let sessionID = activeSessionID else { return }
        if duplicateSnapshot != nil {
            _ = try? await engine.cancelSpaceDuplicates(sessionId: sessionID)
        }
        let task = Task { [weak self] in
            guard let self else { return }
            await self.runDuplicatePoll(sessionID: sessionID, generation: generation)
        }
        duplicateTask = task
    }

    private func runDuplicatePoll(sessionID: String, generation: UInt64) async {
        do {
            let started = try await engine.startSpaceDuplicates(
                sessionId: sessionID,
                minBytes: duplicateMinBytes
            )
            guard generation == duplicateGeneration, activeSessionID == sessionID else { return }
            duplicateSnapshot = started
            while generation == duplicateGeneration, activeSessionID == sessionID {
                let snapshot = try await engine.pollSpaceDuplicates(sessionId: sessionID)
                guard generation == duplicateGeneration, activeSessionID == sessionID else { return }
                duplicateSnapshot = snapshot
                switch snapshot.status {
                case .completed, .cancelled, .failed:
                    duplicateTask = nil
                    return
                case .idle, .scanning, .unknown:
                    try? await Task.sleep(for: .milliseconds(120))
                    if Task.isCancelled { return }
                }
            }
        } catch {
            guard generation == duplicateGeneration else { return }
            duplicateSnapshot = SpaceDuplicateSnapshot(
                sessionID: sessionID,
                status: .failed,
                progress: duplicateSnapshot?.progress
                    ?? SpaceDuplicateProgress(
                        stage: .finished,
                        candidatesCount: 0,
                        hashedFiles: 0,
                        totalToHash: 0,
                        bytesHashed: 0,
                        groupsFound: 0,
                        elapsedMs: 0
                    ),
                page: duplicateSnapshot?.page,
                error: error.localizedDescription
            )
        }
    }
}
