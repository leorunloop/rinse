import CRinse
import Foundation
import RinseContract

/// Rust 内核：经由 C ABI 调用 `rinse-ffi`。整个 App 里只有这个文件接触裸指针。
///
/// 约定见 `crates/rinse-ffi/include/rinse.h`：跨语言只传 UTF-8 JSON；返回的字符串由 Rust 分配，
/// 必须用 `rinse_string_free` 释放，不能 `free()`；失败只有空指针，原因由 Rust 侧写到 stderr。
package struct RustEngine: RinseEngine {
    /// 带 CPU 的采样一律排在这条串行队列上。
    ///
    /// Rust 侧的 CPU 采样器是进程内共享的，按调用顺序配对前后两次读数；并发调用会让各自的
    /// 窗口互相错位。队列因此也是进程内共享的，不随实例走。
    private static let sampleQueue = DispatchQueue(label: "io.rinse.engine.sample", qos: .utility)

    package init() {}

    package func checkCompatibility() throws {
        let linked = rinse_abi_version()
        let expected = UInt32(RINSE_ABI_VERSION)
        guard linked == expected else {
            throw BridgeError.incompatibleABI(linked: linked, expected: expected)
        }
    }

    package func status() async throws -> StatusReport {
        return try await Self.run(on: .global(qos: .userInitiated)) {
            try Self.take(rinse_status_json(nil), as: StatusReport.self, from: "rinse_status_json")
        }
    }

    package func sample() async throws -> StatusReport {
        try await Self.run(on: Self.sampleQueue) {
            try Self.take(rinse_sample_json(nil), as: StatusReport.self, from: "rinse_sample_json")
        }
    }

    package func scan(_ request: ScanRequest) async throws -> Plan {
        return try await Self.run(on: .global(qos: .userInitiated)) {
            let requestJSON = String(decoding: try ContractCodec.encode(request), as: UTF8.self)
            let response = requestJSON.withCString { rinse_scan_json($0) }
            return try Self.take(response, as: Plan.self, from: "rinse_scan_json")
        }
    }

    package func apply(_ request: ApplyRequest) async throws -> ApplyReport {
        try await Self.run(on: .global(qos: .userInitiated)) {
            let requestJSON = String(decoding: try ContractCodec.encode(request), as: UTF8.self)
            let response = requestJSON.withCString { rinse_apply_json($0) }
            return try Self.take(response, as: ApplyReport.self, from: "rinse_apply_json")
        }
    }

    package func rollback(_ request: RollbackRequest) async throws -> RollbackReport {
        try await Self.run(on: .global(qos: .userInitiated)) {
            let requestJSON = String(decoding: try ContractCodec.encode(request), as: UTF8.self)
            let response = requestJSON.withCString { rinse_rollback_json($0) }
            return try Self.take(response, as: RollbackReport.self, from: "rinse_rollback_json")
        }
    }

    /// 枚举第三方已安装应用。
    package func listInstalledApps(home: String) async throws -> [InstalledApp] {
        try await Self.run(on: .global(qos: .userInitiated)) {
            let response = home.withCString { rinse_list_apps_json($0) }
            return try Self.take(
                response,
                as: [InstalledApp].self,
                from: "rinse_list_apps_json",
                versioned: false
            )
        }
    }

    /// 扫描一个 `.app` 的彻底卸载计划。
    package func scanAppUninstall(appPath: String, home: String) async throws -> UninstallPlanReport {
        try await Self.run(on: .global(qos: .userInitiated)) {
            let request = UninstallScanRequest(home: home, appPath: appPath)
            let json = String(decoding: try ContractCodec.encode(request), as: UTF8.self)
            let response = json.withCString { rinse_uninstall_scan_json($0) }
            return try Self.take(response, as: UninstallPlanReport.self, from: "rinse_uninstall_scan_json")
        }
    }

    /// 扫描孤立残留。
    package func scanOrphanResidues(home: String) async throws -> OrphanScanReport {
        try await Self.run(on: .global(qos: .userInitiated)) {
            let response = home.withCString { rinse_orphans_scan_json($0) }
            return try Self.take(response, as: OrphanScanReport.self, from: "rinse_orphans_scan_json")
        }
    }

    /// 执行一次卸载。
    package func applyUninstall(_ request: UninstallApplyRequest) async throws -> UninstallApplyReport {
        try await Self.run(on: .global(qos: .userInitiated)) {
            let json = String(decoding: try ContractCodec.encode(request), as: UTF8.self)
            let response = json.withCString { rinse_uninstall_apply_json($0) }
            let report = try Self.take(
                response,
                as: UninstallApplyReport.self,
                from: "rinse_uninstall_apply_json"
            )
            return report
        }
    }

    /// 合并一次性提权执行结果。
    package func recordUninstallPrivileged(
        _ request: RecordPrivilegedRequest
    ) async throws -> UninstallApplyReport {
        try await Self.run(on: .global(qos: .userInitiated)) {
            let json = String(decoding: try ContractCodec.encode(request), as: UTF8.self)
            let response = json.withCString { rinse_uninstall_record_privileged_json($0) }
            return try Self.take(
                response,
                as: UninstallApplyReport.self,
                from: "rinse_uninstall_record_privileged_json"
            )
        }
    }

    /// 撤销一次卸载。
    package func rollbackUninstall(home: String, batchID: String) async throws -> UninstallRollbackReport {
        try await Self.run(on: .global(qos: .userInitiated)) {
            let request = RollbackRequest(home: home, batchID: batchID)
            let json = String(decoding: try ContractCodec.encode(request), as: UTF8.self)
            let response = json.withCString { rinse_uninstall_rollback_json($0) }
            return try Self.take(
                response,
                as: UninstallRollbackReport.self,
                from: "rinse_uninstall_rollback_json"
            )
        }
    }

    /// 合并系统域提权放回结果。
    package func recordUninstallPrivilegedRollback(
        _ request: RecordPrivilegedRollbackRequest
    ) async throws -> UninstallRollbackReport {
        try await Self.run(on: .global(qos: .userInitiated)) {
            let json = String(decoding: try ContractCodec.encode(request), as: UTF8.self)
            let response = json.withCString { rinse_uninstall_record_privileged_rollback_json($0) }
            return try Self.take(
                response,
                as: UninstallRollbackReport.self,
                from: "rinse_uninstall_record_privileged_rollback_json"
            )
        }
    }

    /// 读取内存诊断快照（ABI 5）。
    package func memoryDrainSnapshot() async throws -> MemoryDrainSnapshotReport {
        try await Self.run(on: .global(qos: .userInitiated)) {
            try Self.take(
                rinse_memory_drain_snapshot_json(),
                as: MemoryDrainSnapshotReport.self,
                from: "rinse_memory_drain_snapshot_json"
            )
        }
    }

    /// 读取持久化配置（ABI 10）。
    package func loadConfig(home: String) async throws -> RinseConfig {
        return try await Self.run(on: .global(qos: .userInitiated)) {
            let request = try ContractCodec.encode(ConfigHomeRequest(home: home))
            let json = String(decoding: request, as: UTF8.self)
            let response = json.withCString { rinse_config_get_json($0) }
            return try Self.take(
                response,
                as: RinseConfig.self,
                from: "rinse_config_get_json",
                versioned: false
            )
        }
    }

    /// 保存规范化后的配置（ABI 10）。
    package func saveConfig(home: String, config: RinseConfig) async throws -> RinseConfig {
        return try await Self.run(on: .global(qos: .userInitiated)) {
            let request = try ContractCodec.encode(
                ConfigUpdateRequest(home: home, config: config)
            )
            let json = String(decoding: request, as: UTF8.self)
            let response = json.withCString { rinse_config_update_json($0) }
            return try Self.take(
                response,
                as: RinseConfig.self,
                from: "rinse_config_update_json",
                versioned: false
            )
        }
    }

    /// 把完整清理报告交给离线规则，生成确定性的复核建议。
    package func reviewClean(
        scopeLabel: String,
        report: ApplyReport
    ) async throws -> ApplyReviewAdvice {
        return try await Self.run(on: .global(qos: .userInitiated)) {
            let data = try ContractCodec.encode(report)
            var object = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
            object["scope_label"] = scopeLabel
            let request = try JSONSerialization.data(withJSONObject: object)
            let json = String(decoding: request, as: UTF8.self)
            let response = json.withCString { rinse_review_apply_json($0) }
            return try Self.take(
                response,
                as: ApplyReviewAdvice.self,
                from: "rinse_review_apply_json",
                versioned: false
            )
        }
    }

    /// 读取定时扫描待处理摘要（ABI 11）。
    package func loadPendingPlan(home: String) async throws -> PendingPlanSnapshot? {
        return try await Self.run(on: .global(qos: .userInitiated)) {
            let request = try ContractCodec.encode(ConfigHomeRequest(home: home))
            let json = String(decoding: request, as: UTF8.self)
            let response = json.withCString { rinse_pending_plan_get_json($0) }
            let envelope = try Self.take(
                response,
                as: PendingPlanEnvelope.self,
                from: "rinse_pending_plan_get_json",
                versioned: false
            )
            return envelope.snapshot
        }
    }

    /// 忽略待处理摘要（ABI 11）。
    package func dismissPendingPlan(home: String) async throws -> PendingPlanSnapshot? {
        return try await Self.run(on: .global(qos: .userInitiated)) {
            let request = try ContractCodec.encode(ConfigHomeRequest(home: home))
            let json = String(decoding: request, as: UTF8.self)
            let response = json.withCString { rinse_pending_plan_dismiss_json($0) }
            let envelope = try Self.take(
                response,
                as: PendingPlanEnvelope.self,
                from: "rinse_pending_plan_dismiss_json",
                versioned: false
            )
            return envelope.snapshot
        }
    }

    /// 在 `queue` 上执行一段阻塞的调用，把结果交回 Swift 并发。
    ///
    /// 这些 C 函数会阻塞线程（扫描可达数十秒），所以交给 GCD，不占用 Swift 并发的协作线程池。
    static func run<Value: Sendable>(
        on queue: DispatchQueue,
        _ work: @escaping @Sendable () throws -> Value
    ) async throws -> Value {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                continuation.resume(with: Result { try work() })
            }
        }
    }

    /// 接管 Rust 交出来的堆字符串：解码成 `Payload`，并释放原指针。
    ///
    /// `function` 是返回这个指针的 C 函数名，只用于错误说明。
    static func take<Payload: Decodable>(
        _ pointer: UnsafeMutablePointer<CChar>?,
        as type: Payload.Type,
        from function: String,
        versioned: Bool = true
    ) throws -> Payload {
        guard let pointer else { throw BridgeError.noResponse(function: function) }
        defer { rinse_string_free(pointer) }
        // 先拷贝成 `Data` 再解码：指针在本函数返回时就被释放。
        let json = Data(bytes: pointer, count: strlen(pointer))
        return versioned
            ? try ContractCodec.decode(type, from: json)
            : try ContractCodec.decodeUnversioned(type, from: json)
    }
}

private struct ConfigHomeRequest: Encodable {
    let home: String
}

private struct ConfigUpdateRequest: Encodable {
    let home: String
    let config: RinseConfig
}

/// 调用 Rust 内核失败的原因。
package enum BridgeError: LocalizedError, Equatable {
    /// 实际链接到的库，与编译时用的头文件不是同一个 ABI 版本。
    case incompatibleABI(linked: UInt32, expected: UInt32)
    /// C 函数返回了空指针。具体原因在 Rust 侧的 stderr 里，这一层拿不到。
    case noResponse(function: String)

    package var errorDescription: String? {
        switch self {
        case .incompatibleABI(let linked, let expected):
            return "链接的 Rust 库 ABI 版本是 \(linked)，本 App 需要 \(expected)，请重新构建"
        case .noResponse(let function):
            return "\(function) 没有返回结果。原因由内核写在标准错误输出里，从终端启动本 App 可以看到"
        }
    }
}
