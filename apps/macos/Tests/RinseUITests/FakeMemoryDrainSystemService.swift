import Foundation
import RinseContract

/// 内存释放系统动作的纯内存假实现。
final class FakeMemoryDrainSystemService: MemoryDrainSystemService, @unchecked Sendable {
    var occupancy: [Int32: RunningAppOccupancy] = [:]
    var outcomes: [DrainExitOutcome] = []
    var quitTargets: [DrainQuitTarget] = []
    var activated: [(Int32, String?)] = []
    var resetStatus: SubprocessResetStatus = .terminated
    var reclaimStatus: SystemCacheReclaimStatus = .succeeded
    var resetPIDs: [Int32] = []
    var reclaimCount = 0

    init() {}

    func probeRunningApps() -> [Int32: RunningAppOccupancy] {
        occupancy
    }

    func gentlyTerminateApps(
        _ targets: [DrainQuitTarget],
        timeout: Duration
    ) async -> [DrainExitOutcome] {
        quitTargets = targets
        if !outcomes.isEmpty {
            return outcomes
        }
        return targets.map { target in
            DrainExitOutcome(
                id: target.groupID,
                name: target.name,
                primaryPID: target.primaryPID,
                bundleID: target.bundleID,
                footprintBytes: target.footprintBytes,
                status: .exited
            )
        }
    }

    func activateApp(pid: Int32, bundleID: String?) {
        activated.append((pid, bundleID))
    }

    func resetSubprocess(pid: Int32) async -> SubprocessResetStatus {
        resetPIDs.append(pid)
        return resetStatus
    }

    func reclaimSystemCaches() async -> SystemCacheReclaimStatus {
        reclaimCount += 1
        return reclaimStatus
    }
}
