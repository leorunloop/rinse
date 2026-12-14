import RinseContract

extension SpaceViewModel {
    /// 排除成功后移除暂存项并刷新当前视图。
    package func reloadAfterExclusion(_ entry: SpaceEntry) async {
        stagedEntries.removeValue(forKey: entry.id)
        await reconcileExclusions([entry.path])
    }

    /// 按新增的排除路径级联清理暂存项，并原地刷新当前视图。
    ///
    /// 不重扫：配置变化只影响保护态与暂存队列，当前目录、切片和重复组可直接复用。
    package func reconcileExclusions(_ excludedPaths: [String]) async {
        let normalized = excludedPaths.filter { !$0.isEmpty }
        guard !normalized.isEmpty else { return }
        stagedEntries = stagedEntries.filter { _, staged in
            !normalized.contains { excluded in
                staged.path == excluded || staged.path.hasPrefix(excluded + "/")
            }
        }
        errorMessage = nil
        guard phase == .browsing else { return }
        await reloadCurrentView()
        if duplicateSnapshot?.page != nil {
            await refreshDuplicatesAfterApply()
        }
    }
}
