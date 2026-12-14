import AppKit
import Foundation
import RinseContract

extension SpaceViewModel {
    /// 扫描完成后并行拉取诊断与快照；失败时静默保留已有内容。
    func loadInsightAndSnapshots(sessionID: String) async {
        async let insight = try? engine.getSpaceInsight(sessionId: sessionID)
        async let snapshots = try? engine.listSpaceSnapshots(
            sessionId: sessionID,
            mountPoint: nil
        )
        let (loadedInsight, loadedSnapshots) = await (insight, snapshots)
        guard self.sessionID == sessionID else { return }
        if let loadedInsight {
            insightReport = loadedInsight
        }
        if let loadedSnapshots {
            snapshotReport = loadedSnapshots
        }
    }

    /// 清理后刷新诊断，不需要重扫目录。
    func refreshInsight() async {
        guard let sessionID else { return }
        guard let report = try? await engine.getSpaceInsight(sessionId: sessionID) else { return }
        guard self.sessionID == sessionID else { return }
        insightReport = report
    }

    /// 打开只读快照弹窗，没有缓存时再查询。
    package func openSnapshotsSheet() {
        isShowingSnapshotsSheet = true
        guard snapshotReport == nil else { return }
        Task { await refreshSnapshots() }
    }

    /// 刷新当前卷的 APFS 本地快照。
    package func refreshSnapshots() async {
        guard !isLoadingSnapshots else { return }
        isLoadingSnapshots = true
        defer { isLoadingSnapshots = false }
        let requestedSession = sessionID
        guard
            let report = try? await engine.listSpaceSnapshots(
                sessionId: requestedSession,
                mountPoint: nil
            )
        else { return }
        guard sessionID == requestedSession else { return }
        snapshotReport = report
    }

    /// 复制只读的终端参考命令。
    package func copySnapshotCommand(_ command: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        _ = pasteboard.setString(command, forType: .string)
    }

    /// 新扫描、取消或回到引导页时清除诊断与快照状态。
    func resetInsightState() {
        insightReport = nil
        snapshotReport = nil
        isLoadingSnapshots = false
        isShowingSnapshotsSheet = false
    }
}
