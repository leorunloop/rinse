import Foundation
import RinseContract
import os

/// 假内核发出的失败；`localizedDescription` 就是构造时给的那句话。
struct FakeEngineFailure: LocalizedError, Equatable {
    let errorDescription: String?

    init(_ description: String) {
        errorDescription = description
    }
}

/// 内存里的假内核：每个入口返回测试事先摆好的结果，并记下自己被怎样调用过。
final class FakeEngine: RinseEngine, @unchecked Sendable {
    private struct State: Sendable {
        var incompatibility: FakeEngineFailure?
        var sampleResult: Result<StatusReport, FakeEngineFailure> = .success(.fixture())
        var statusResult: Result<StatusReport, FakeEngineFailure> = .success(.fixture())
        var scanResult: Result<Plan, FakeEngineFailure> = .success(.fixture())
        var applyResult: Result<ApplyReport, FakeEngineFailure> = .success(.fixture())
        var rollbackResult: Result<RollbackReport, FakeEngineFailure> = .success(.fixture())
        var listAppsResult: Result<[InstalledApp], FakeEngineFailure> = .success([])
        var uninstallScanResult: Result<UninstallPlanReport, FakeEngineFailure> =
            .failure(FakeEngineFailure("未配置卸载扫描结果"))
        var orphanScanResult: Result<OrphanScanReport, FakeEngineFailure> =
            .failure(FakeEngineFailure("未配置孤立残留结果"))
        var uninstallApplyResult: Result<UninstallApplyReport, FakeEngineFailure> =
            .failure(FakeEngineFailure("未配置卸载执行结果"))
        var recordPrivilegedResult: Result<UninstallApplyReport, FakeEngineFailure> =
            .failure(FakeEngineFailure("未配置提权结果"))
        var uninstallRollbackResult: Result<UninstallRollbackReport, FakeEngineFailure> =
            .failure(FakeEngineFailure("未配置卸载回滚结果"))
        var recordPrivilegedRollbackResult: Result<UninstallRollbackReport, FakeEngineFailure> =
            .failure(FakeEngineFailure("未配置提权回滚结果"))
        var memoryDrainResult: Result<MemoryDrainSnapshotReport, FakeEngineFailure> =
            .failure(FakeEngineFailure("未配置内存诊断快照"))
        var configResult: Result<RinseConfig, FakeEngineFailure> = .success(.default)
        var saveConfigResult: Result<RinseConfig, FakeEngineFailure>?
        var configRequests: [String] = []
        var saveConfigRequests: [(String, RinseConfig)] = []
        var pendingPlanResult: Result<PendingPlanSnapshot?, FakeEngineFailure> = .success(nil)
        var dismissPendingPlanResult: Result<PendingPlanSnapshot?, FakeEngineFailure> = .success(nil)
        var pendingPlanHomes: [String] = []
        var dismissPendingPlanHomes: [String] = []
        var uninstallScanRequests: [(String, String)] = []
        var orphanScanHomes: [String] = []
        var uninstallApplyRequests: [UninstallApplyRequest] = []
        var recordPrivilegedRequests: [RecordPrivilegedRequest] = []
        var uninstallRollbackRequests: [(String, String)] = []
        var recordPrivilegedRollbackRequests: [RecordPrivilegedRollbackRequest] = []
        var uninstallEvents: [String] = []
        var sampleCallCount = 0
        var statusCallCount = 0
        var scanRequests: [ScanRequest] = []
        var applyRequests: [ApplyRequest] = []
        var rollbackRequests: [RollbackRequest] = []
        var isHoldingScans = false
        var heldScan: CheckedContinuation<Void, Never>?
    }

    private let state: OSAllocatedUnfairLock<State>

    /// - Parameter incompatibility: 非空时，`checkCompatibility()` 以它失败。
    init(incompatibility: FakeEngineFailure? = nil) {
        state = OSAllocatedUnfairLock(initialState: State(incompatibility: incompatibility))
    }

    // MARK: 摆结果

    func setSampleResult(_ result: Result<StatusReport, FakeEngineFailure>) {
        state.withLock { $0.sampleResult = result }
    }

    func setStatusResult(_ result: Result<StatusReport, FakeEngineFailure>) {
        state.withLock { $0.statusResult = result }
    }

    func setScanResult(_ result: Result<Plan, FakeEngineFailure>) {
        state.withLock { $0.scanResult = result }
    }

    func setApplyResult(_ result: Result<ApplyReport, FakeEngineFailure>) {
        state.withLock { $0.applyResult = result }
    }

    func setRollbackResult(_ result: Result<RollbackReport, FakeEngineFailure>) {
        state.withLock { $0.rollbackResult = result }
    }

    func setListAppsResult(_ result: Result<[InstalledApp], FakeEngineFailure>) {
        state.withLock { $0.listAppsResult = result }
    }

    func setUninstallScanResult(_ result: Result<UninstallPlanReport, FakeEngineFailure>) {
        state.withLock { $0.uninstallScanResult = result }
    }

    func setOrphanScanResult(_ result: Result<OrphanScanReport, FakeEngineFailure>) {
        state.withLock { $0.orphanScanResult = result }
    }

    func setUninstallApplyResult(_ result: Result<UninstallApplyReport, FakeEngineFailure>) {
        state.withLock { $0.uninstallApplyResult = result }
    }

    func setRecordPrivilegedResult(_ result: Result<UninstallApplyReport, FakeEngineFailure>) {
        state.withLock { $0.recordPrivilegedResult = result }
    }

    func setUninstallRollbackResult(_ result: Result<UninstallRollbackReport, FakeEngineFailure>) {
        state.withLock { $0.uninstallRollbackResult = result }
    }

    func setRecordPrivilegedRollbackResult(
        _ result: Result<UninstallRollbackReport, FakeEngineFailure>
    ) {
        state.withLock { $0.recordPrivilegedRollbackResult = result }
    }

    func setMemoryDrainResult(_ result: Result<MemoryDrainSnapshotReport, FakeEngineFailure>) {
        state.withLock { $0.memoryDrainResult = result }
    }

    /// 之后的扫描停在半路，直到调用 ``releaseHeldScan()``。
    func holdScans() {
        state.withLock { $0.isHoldingScans = true }
    }

    /// 放行停在半路的那次扫描。
    func releaseHeldScan() {
        let held = state.withLock { state in
            defer { state.heldScan = nil }
            return state.heldScan
        }
        held?.resume()
    }

    // MARK: 查调用记录

    var sampleCallCount: Int { state.withLock { $0.sampleCallCount } }
    var statusCallCount: Int { state.withLock { $0.statusCallCount } }
    var scanRequests: [ScanRequest] { state.withLock { $0.scanRequests } }
    var applyRequests: [ApplyRequest] { state.withLock { $0.applyRequests } }
    var rollbackRequests: [RollbackRequest] { state.withLock { $0.rollbackRequests } }
    var uninstallScanRequests: [(String, String)] { state.withLock { $0.uninstallScanRequests } }
    var orphanScanHomes: [String] { state.withLock { $0.orphanScanHomes } }
    var uninstallApplyRequests: [UninstallApplyRequest] {
        state.withLock { $0.uninstallApplyRequests }
    }
    var recordPrivilegedRequests: [RecordPrivilegedRequest] {
        state.withLock { $0.recordPrivilegedRequests }
    }
    var uninstallRollbackRequests: [(String, String)] {
        state.withLock { $0.uninstallRollbackRequests }
    }
    var recordPrivilegedRollbackRequests: [RecordPrivilegedRollbackRequest] {
        state.withLock { $0.recordPrivilegedRollbackRequests }
    }
    var uninstallEvents: [String] { state.withLock { $0.uninstallEvents } }
    var hasHeldScan: Bool { state.withLock { $0.heldScan != nil } }

    // MARK: RinseEngine

    func checkCompatibility() throws {
        if let incompatibility = state.withLock({ $0.incompatibility }) {
            throw incompatibility
        }
    }

    func status() async throws -> StatusReport {
        try state.withLock { state in
            state.statusCallCount += 1
            return state.statusResult
        }
        .get()
    }

    func sample() async throws -> StatusReport {
        try state.withLock { state in
            state.sampleCallCount += 1
            return state.sampleResult
        }
        .get()
    }

    func scan(_ request: ScanRequest) async throws -> Plan {
        let shouldHold = state.withLock { state in
            state.scanRequests.append(request)
            return state.isHoldingScans
        }
        if shouldHold {
            await withCheckedContinuation { continuation in
                state.withLock { $0.heldScan = continuation }
            }
        }
        return try state.withLock { $0.scanResult }.get()
    }

    func apply(_ request: ApplyRequest) async throws -> ApplyReport {
        try state.withLock { state in
            state.applyRequests.append(request)
            return state.applyResult
        }
        .get()
    }

    func rollback(_ request: RollbackRequest) async throws -> RollbackReport {
        try state.withLock { state in
            state.rollbackRequests.append(request)
            return state.rollbackResult
        }
        .get()
    }

    func listInstalledApps(home: String) async throws -> [InstalledApp] {
        try state.withLock { $0.listAppsResult }.get()
    }

    func scanAppUninstall(appPath: String, home: String) async throws -> UninstallPlanReport {
        try state.withLock { state in
            state.uninstallScanRequests.append((appPath, home))
            return state.uninstallScanResult
        }.get()
    }

    func scanOrphanResidues(home: String) async throws -> OrphanScanReport {
        try state.withLock { state in
            state.orphanScanHomes.append(home)
            return state.orphanScanResult
        }.get()
    }

    func applyUninstall(_ request: UninstallApplyRequest) async throws -> UninstallApplyReport {
        try state.withLock { state in
            state.uninstallApplyRequests.append(request)
            state.uninstallEvents.append("apply")
            return state.uninstallApplyResult
        }.get()
    }

    func recordUninstallPrivileged(
        _ request: RecordPrivilegedRequest
    ) async throws -> UninstallApplyReport {
        try state.withLock { state in
            state.recordPrivilegedRequests.append(request)
            state.uninstallEvents.append("recordPrivileged")
            return state.recordPrivilegedResult
        }.get()
    }

    func rollbackUninstall(home: String, batchID: String) async throws -> UninstallRollbackReport {
        try state.withLock { state in
            state.uninstallRollbackRequests.append((home, batchID))
            state.uninstallEvents.append("rollback")
            return state.uninstallRollbackResult
        }.get()
    }

    func recordUninstallPrivilegedRollback(
        _ request: RecordPrivilegedRollbackRequest
    ) async throws -> UninstallRollbackReport {
        try state.withLock { state in
            state.recordPrivilegedRollbackRequests.append(request)
            state.uninstallEvents.append("recordPrivilegedRollback")
            return state.recordPrivilegedRollbackResult
        }.get()
    }

    func memoryDrainSnapshot() async throws -> MemoryDrainSnapshotReport {
        try state.withLock { $0.memoryDrainResult }.get()
    }

    func setPendingPlan(_ plan: PendingPlanSnapshot?) {
        state.withLock { $0.pendingPlanResult = .success(plan) }
    }

    func setConfig(_ config: RinseConfig) {
        state.withLock { $0.configResult = .success(config) }
    }

    func loadConfig(home: String) async throws -> RinseConfig {
        try state.withLock { state in
            state.configRequests.append(home)
            return state.configResult
        }.get()
    }

    func saveConfig(home: String, config: RinseConfig) async throws -> RinseConfig {
        try state.withLock { state in
            state.saveConfigRequests.append((home, config))
            if let result = state.saveConfigResult { return result }
            state.configResult = .success(config)
            return .success(config)
        }.get()
    }

    func setDismissPendingPlanResult(_ plan: PendingPlanSnapshot?) {
        state.withLock { $0.dismissPendingPlanResult = .success(plan) }
    }

    func loadPendingPlan(home: String) async throws -> PendingPlanSnapshot? {
        try state.withLock { state in
            state.pendingPlanHomes.append(home)
            return state.pendingPlanResult
        }.get()
    }

    func dismissPendingPlan(home: String) async throws -> PendingPlanSnapshot? {
        try state.withLock { state in
            state.dismissPendingPlanHomes.append(home)
            return state.dismissPendingPlanResult
        }.get()
    }

    var pendingPlanHomeCalls: [String] {
        state.withLock { $0.pendingPlanHomes }
    }

    var dismissPendingPlanCalls: [String] {
        state.withLock { $0.dismissPendingPlanHomes }
    }

    var saveConfigRequests: [(String, RinseConfig)] {
        state.withLock { $0.saveConfigRequests }
    }

    var loadConfigHomes: [String] {
        state.withLock { $0.configRequests }
    }
}
