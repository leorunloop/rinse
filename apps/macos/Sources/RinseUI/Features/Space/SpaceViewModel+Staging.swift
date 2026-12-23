import Foundation
import RinseContract

extension SpaceViewModel {
    /// 当前扫描范围的展示名。
    package var scopeTitle: String {
        switch scope {
        case .home: "主目录"
        case .fullDisk: "整个磁盘"
        case .customPath(let path):
            URL(fileURLWithPath: path).lastPathComponent
        }
    }

    /// 当前视角是否有面包屑。
    package var isDirectoryMode: Bool {
        mode == .directory
    }

    /// 当前目录是否可以返回上级。
    package var canGoBack: Bool {
        isDirectoryMode && breadcrumbs.count > 1
    }

    /// 当前高亮项。
    package var selectedEntry: SpaceEntry? {
        visibleEntries.first { $0.id == selectedEntryID }
    }

    /// 当前视角下实际可见并可键盘选中的列表项。
    package var visibleEntries: [SpaceEntry] {
        if mode == .duplicates {
            return duplicateSnapshot?.page?.groups.flatMap(\.entries) ?? []
        }
        return entries
    }

    /// 当前门槛是否还能继续放宽。
    package var canRelaxThreshold: Bool {
        switch mode {
        case .largeFiles: largeFileThreshold > 100_000_000
        case .staleFiles: staleDays > 90
        case .duplicates: duplicateMinBytes > 1_000_000
        case .directory, .installersArchives,
            .buildArtifacts, .mediaProjects, .modelImages:
            false
        }
    }

    /// 进入目录。
    package func open(_ entry: SpaceEntry) async {
        guard entry.kind == .dir, let sessionID = activeSessionID else { return }
        selectedEntryID = nil
        await loadChildren(sessionID: sessionID, nodeID: entry.id)
    }

    /// 按节点 ID 进入目录，供面包屑使用。
    package func openDirectory(id: UInt32) async {
        guard let sessionID = activeSessionID else { return }
        selectedEntryID = nil
        await loadChildren(sessionID: sessionID, nodeID: id)
    }

    /// 返回上级目录。
    package func goBack() async {
        guard canGoBack, let parent = breadcrumbs.dropLast().last,
            let sessionID = activeSessionID
        else { return }
        selectedEntryID = nil
        await loadChildren(sessionID: sessionID, nodeID: parent.id)
    }

    /// 高亮一行。
    package func select(_ entry: SpaceEntry) {
        selectedEntryID = entry.id
    }

    /// 键盘移动高亮行。
    package func moveSelection(by delta: Int) {
        let items = visibleEntries
        guard !items.isEmpty else { return }
        let current =
            selectedEntryID.flatMap { id in items.firstIndex { $0.id == id } }
            ?? (delta < 0 ? items.count : -1)
        let next = min(max(current + delta, 0), items.count - 1)
        selectedEntryID = items[next].id
    }

    /// 激活高亮行：目录下钻，文件留给 Quick Look。
    package func activateSelection() async {
        guard let selectedEntry else { return }
        if selectedEntry.kind == .dir {
            await open(selectedEntry)
        }
    }

    /// 是否允许勾选暂存；受保护与云端占位项永不进入写路径。
    package func canStage(_ entry: SpaceEntry) -> Bool {
        !entry.protected
            && !entry.tags.contains(.protected)
            && !entry.tags.contains(.dataless)
    }

    /// 勾选或取消暂存。
    package func toggleStage(_ entry: SpaceEntry) {
        guard canStage(entry) else { return }
        if stagedEntries[entry.id] == nil,
            let group = duplicateGroup(containing: entry),
            isLockedAsLastDuplicateCopy(entry, in: group)
        {
            errorMessage = "每组重复文件至少保留 1 份，最后一份副本不能加入待清理"
            return
        }
        if stagedEntries.removeValue(forKey: entry.id) == nil {
            stagedEntries[entry.id] = entry
        }
    }

    /// 清空暂存。
    package func clearStaging() {
        stagedEntries.removeAll()
    }

    /// 清理扫描态与完成横幅。
    package func resetStaging() {
        stagedEntries.removeAll()
        isShowingConfirmSheet = false
        lastApplyReport = nil
        lastRollbackReport = nil
    }

    /// 去重后的暂存项：父目录已选时，子项不再重复计入体积。
    package var effectiveStagedEntries: [SpaceEntry] {
        let ordered = stagedEntries.values.sorted { $0.path.count < $1.path.count }
        var kept: [SpaceEntry] = []
        for entry in ordered {
            let isNested = kept.contains { parent in
                entry.path.hasPrefix(parent.path + "/")
            }
            if !isNested {
                kept.append(entry)
            }
        }
        return kept
    }

    /// 去重后的预计释放体积。
    package var stagedAllocBytes: UInt64 {
        effectiveStagedEntries.reduce(0) { $0 + $1.allocBytes }
    }

    /// 打开二次确认清单。
    package func requestApply() {
        guard !effectiveStagedEntries.isEmpty, !isApplying else { return }
        isShowingConfirmSheet = true
    }

    /// 执行暂存清理，成功后局部刷新并清除已移出的暂存项。
    package func applyStaged() async {
        let candidates = effectiveStagedEntries
        guard !candidates.isEmpty, !isApplying else { return }
        isApplying = true
        do {
            let report = try await sendApply(nodeIDs: candidates.map(\.id))
            lastApplyReport = report
            lastRollbackReport = nil
            lastReview = try? await engine.reviewClean(
                scopeLabel: "空间透视",
                report: report.apply
            )
            adoptVolume(report.volume)
            discardTrashedStaging(report)
            isShowingConfirmSheet = false
            await reloadCurrentView()
            await refreshDuplicatesAfterApply()
            await refreshInsight()
            await onMutated?()
        } catch {
            failApply(error)
        }
        isApplying = false
    }

    /// 撤销最近一次清理；空间树已被摘除，因此重扫恢复节点。
    package func rollbackLastApply() async {
        guard let batchID = lastApplyReport?.apply.batchID,
            lastApplyReport?.apply.canRollback == true,
            !isApplying
        else { return }
        isApplying = true
        do {
            let applied = lastApplyReport
            let rollback = try await sendRollback(batchID: batchID)
            await rescan()
            lastApplyReport = applied
            lastRollbackReport = rollback
            await onMutated?()
        } catch {
            failApply(error)
        }
        isApplying = false
    }

    /// 关闭完成横幅。
    package func dismissApplyResult() {
        lastApplyReport = nil
        lastRollbackReport = nil
        lastReview = nil
    }

    /// 把暂存节点交给引擎移入废纸篓。
    func sendApply(nodeIDs: [UInt32]) async throws -> SpaceApplyReport {
        guard let sessionID = activeSessionID else { throw CancellationError() }
        return try await engine.applySpaceNodes(sessionId: sessionID, nodeIds: nodeIDs)
    }

    /// 撤销指定批次。
    func sendRollback(batchID: String) async throws -> RollbackReport {
        try await engine.rollback(RollbackRequest(home: NSHomeDirectory(), batchID: batchID))
    }

    /// 用清理报告的新卷摘要替换本地快照，避免整页重扫。
    func adoptVolume(_ volume: SpaceVolumeSummary?) {
        guard let volume, let snapshot else { return }
        adoptSnapshot(
            SpaceScanSnapshot(
                sessionID: snapshot.sessionID,
                status: snapshot.status,
                progress: snapshot.progress,
                volume: volume,
                rootID: snapshot.rootID,
                totalNodes: snapshot.totalNodes,
                error: snapshot.error
            ))
    }

    /// 记录一次暂存清理失败。
    func failApply(_ error: any Error) {
        errorMessage = error.localizedDescription
        isShowingConfirmSheet = false
    }

    private func discardTrashedStaging(_ report: SpaceApplyReport) {
        guard let sessionID = activeSessionID else {
            stagedEntries.removeAll()
            return
        }
        let prefix = "space-\(sessionID)-"
        var trashedIDs = Set<UInt32>()
        var trashedPaths = Set<String>()
        for outcome in report.apply.trashedOutcomes {
            let id =
                outcome.findingID.hasPrefix(prefix)
                ? UInt32(outcome.findingID.dropFirst(prefix.count))
                : nil
            if let id {
                trashedIDs.insert(id)
            }
            if let path = id.flatMap({ stagedEntries[$0]?.path }) {
                trashedPaths.insert(path)
            } else if !outcome.path.isEmpty {
                trashedPaths.insert(outcome.path)
            }
        }
        stagedEntries = stagedEntries.filter { key, entry in
            if trashedIDs.contains(key) {
                return false
            }
            return !trashedPaths.contains { entry.path.hasPrefix($0 + "/") }
        }
    }
}
