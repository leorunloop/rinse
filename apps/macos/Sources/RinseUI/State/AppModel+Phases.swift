import Foundation
import RinseContract

extension AppModel {
    /// 扫描进行到哪一步。
    package enum ScanPhase: Equatable, Sendable {
        /// 还没扫描过。
        case idle
        case scanning
        /// 最近一次扫描成功，结果在 ``AppModel/lastScan``。
        case done
        /// 最近一次扫描失败，附给人看的原因。
        case failed(String)
    }

    /// 一键清理进行到哪一步。
    package enum CleanPhase: Equatable, Sendable {
        /// 没有正在进行的清理，也没有上一次清理的结果。
        case idle
        /// 正在把文件移入废纸篓。
        case applying
        /// 最近一次清理完成，附完整报告。
        case applied(ApplyReport)
        /// 正在按 journal 逆序放回。
        case rollingBack(batchID: String)
        /// 最近一次撤销完成，附完整报告。
        case rolledBack(RollbackReport)
        /// 清理或撤销失败，附给人看的原因。
        case failed(String)
    }

    /// 当前是否正在清理或撤销：期间要锁住重扫与勾选，防止并发重入。
    package var isCleaning: Bool {
        switch cleanPhase {
        case .applying, .rollingBack: return true
        case .idle, .applied, .rolledBack, .failed: return false
        }
    }

    /// 返回概览首页；若正在扫描，任务继续在后台完成。
    package func openOverview() {
        switchRoute(.overview)
    }

    /// 切到独立扫描页展示最近一次扫描结果（或当前状态）。
    package func openScanResults() {
        switchRoute(.scan)
    }

    /// 切到软件卸载页；不会打断后台扫描。
    package func openUninstall() {
        switchRoute(.uninstall)
    }

    /// 切到空间透视页；不触发扫描，也不打断后台空间扫描。
    package func openSpace() {
        switchRoute(.space)
    }

    /// 切到智能顾问页；不打断后台扫描。
    package func openAdvisor() {
        switchRoute(.advisor)
    }
}
