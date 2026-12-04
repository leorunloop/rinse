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
final class FakeEngine: RinseEngine {
    private struct State: Sendable {
        var incompatibility: FakeEngineFailure?
        var sampleResult: Result<StatusReport, FakeEngineFailure> = .success(.fixture())
        var statusResult: Result<StatusReport, FakeEngineFailure> = .success(.fixture())
        var scanResult: Result<Plan, FakeEngineFailure> = .success(.fixture())
        var applyResult: Result<ApplyReport, FakeEngineFailure> = .success(.fixture())
        var rollbackResult: Result<RollbackReport, FakeEngineFailure> = .success(.fixture())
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
}
