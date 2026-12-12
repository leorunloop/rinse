import Foundation
import RinseContract

/// 内存释放系统动作的纯内存假实现。
final class FakeMemoryDrainSystemService: MemoryDrainSystemService, @unchecked Sendable {
    var resetStatus: SubprocessResetStatus = .terminated
    var resetStatusesByPID: [Int32: SubprocessResetStatus] = [:]
    var resetDelay: Duration = .zero
    var reclaimStatus: SystemCacheReclaimStatus = .succeeded
    var resetPIDs: [Int32] = []
    var reclaimCount = 0

    init() {}

    func resetSubprocess(pid: Int32) async -> SubprocessResetStatus {
        if resetDelay != .zero {
            try? await Task.sleep(for: resetDelay)
        }
        resetPIDs.append(pid)
        return resetStatusesByPID[pid] ?? resetStatus
    }

    func reclaimSystemCaches() async -> SystemCacheReclaimStatus {
        reclaimCount += 1
        return reclaimStatus
    }
}
