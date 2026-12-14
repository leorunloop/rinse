import CRinse
import Foundation
import RinseContract

/// ABI 9 的空间透视入口：所有阻塞调用都在后台队列执行，返回值统一交给 ``RustEngine/take`` 释放。
extension RustEngine {
    /// 启动一次空间扫描。
    package func startSpaceScan(scope: SpaceScanScope) async throws -> SpaceScanStartResponse {
        try await Self.run(on: .global(qos: .userInitiated)) {
            let request = SpaceScanStartRequest(scope: scope)
            return try Self.callSpace(
                request,
                as: SpaceScanStartResponse.self,
                function: "rinse_space_scan_start_json"
            ) { json in
                json.withCString { rinse_space_scan_start_json($0) }
            }
        }
    }

    /// 轮询空间扫描进度。
    package func pollSpaceScan(sessionId: String) async throws -> SpaceScanSnapshot {
        try await Self.run(on: .global(qos: .userInitiated)) {
            try Self.callSpace(
                SpaceSessionRequest(sessionID: sessionId),
                as: SpaceScanSnapshot.self,
                function: "rinse_space_scan_poll_json"
            ) { json in
                json.withCString { rinse_space_scan_poll_json($0) }
            }
        }
    }

    /// 取消空间扫描。
    package func cancelSpaceScan(sessionId: String) async throws -> SpaceScanSnapshot {
        try await Self.run(on: .global(qos: .userInitiated)) {
            try Self.callSpace(
                SpaceSessionRequest(sessionID: sessionId),
                as: SpaceScanSnapshot.self,
                function: "rinse_space_scan_cancel_json"
            ) { json in
                json.withCString { rinse_space_scan_cancel_json($0) }
            }
        }
    }

    /// 查询一层目录子节点。
    package func listSpaceChildren(
        sessionId: String,
        nodeId: UInt32,
        sort: SpaceSortBy,
        limit: UInt32
    ) async throws -> SpaceChildrenPage {
        try await Self.run(on: .global(qos: .userInitiated)) {
            let request = SpaceChildrenRequest(
                sessionID: sessionId,
                nodeID: nodeId,
                sort: sort,
                limit: limit
            )
            return try Self.callSpace(
                request,
                as: SpaceChildrenPage.self,
                function: "rinse_space_list_children_json"
            ) { json in
                json.withCString { rinse_space_list_children_json($0) }
            }
        }
    }

    /// 查询快捷切片。
    package func querySpaceSlice(
        sessionId: String,
        query: SpaceSliceQuery
    ) async throws -> SpaceSlicePage {
        try await Self.run(on: .global(qos: .userInitiated)) {
            let request = SpaceSliceRequest(sessionID: sessionId, query: query)
            return try Self.callSpace(
                request,
                as: SpaceSlicePage.self,
                function: "rinse_space_query_slice_json"
            ) { json in
                json.withCString { rinse_space_query_slice_json($0) }
            }
        }
    }

    /// 启动重复文件查重。
    package func startSpaceDuplicates(
        sessionId: String,
        minBytes: UInt64
    ) async throws -> SpaceDuplicateSnapshot {
        try await Self.run(on: .global(qos: .userInitiated)) {
            let request = SpaceDuplicateStartRequest(sessionID: sessionId, minBytes: minBytes)
            return try Self.callSpace(
                request,
                as: SpaceDuplicateSnapshot.self,
                function: "rinse_space_duplicates_start_json"
            ) { json in
                json.withCString { rinse_space_duplicates_start_json($0) }
            }
        }
    }

    /// 轮询重复文件查重。
    package func pollSpaceDuplicates(sessionId: String) async throws -> SpaceDuplicateSnapshot {
        try await Self.run(on: .global(qos: .userInitiated)) {
            try Self.callSpace(
                SpaceSessionRequest(sessionID: sessionId),
                as: SpaceDuplicateSnapshot.self,
                function: "rinse_space_duplicates_poll_json"
            ) { json in
                json.withCString { rinse_space_duplicates_poll_json($0) }
            }
        }
    }

    /// 取消重复文件查重。
    package func cancelSpaceDuplicates(sessionId: String) async throws -> SpaceDuplicateSnapshot {
        try await Self.run(on: .global(qos: .userInitiated)) {
            try Self.callSpace(
                SpaceSessionRequest(sessionID: sessionId),
                as: SpaceDuplicateSnapshot.self,
                function: "rinse_space_duplicates_cancel_json"
            ) { json in
                json.withCString { rinse_space_duplicates_cancel_json($0) }
            }
        }
    }

    /// 将勾选节点安全移入废纸篓。
    package func applySpaceNodes(
        sessionId: String,
        nodeIds: [UInt32]
    ) async throws -> SpaceApplyReport {
        try await Self.run(on: .global(qos: .userInitiated)) {
            let request = SpaceApplyRequest(sessionID: sessionId, nodeIDs: nodeIds)
            return try Self.callSpace(
                request,
                as: SpaceApplyReport.self,
                function: "rinse_space_apply_json"
            ) { json in
                json.withCString { rinse_space_apply_json($0) }
            }
        }
    }

    /// 释放空间扫描会话。
    package func freeSpaceSession(sessionId: String) async throws -> SpaceSessionFreeResponse {
        try await Self.run(on: .global(qos: .userInitiated)) {
            try Self.callSpace(
                SpaceSessionRequest(sessionID: sessionId),
                as: SpaceSessionFreeResponse.self,
                function: "rinse_space_session_free_json"
            ) { json in
                json.withCString { rinse_space_session_free_json($0) }
            }
        }
    }

    /// 查询 APFS 本地快照；只读。
    package func listSpaceSnapshots(
        sessionId: String?,
        mountPoint: String?
    ) async throws -> SpaceSnapshotReport {
        try await Self.run(on: .global(qos: .userInitiated)) {
            let request = SpaceSnapshotsRequest(sessionID: sessionId, mountPoint: mountPoint)
            return try Self.callSpace(
                request,
                as: SpaceSnapshotReport.self,
                function: "rinse_space_snapshots_json"
            ) { json in
                json.withCString { rinse_space_snapshots_json($0) }
            }
        }
    }

    /// 查询启发式空间诊断。
    package func getSpaceInsight(sessionId: String) async throws -> SpaceInsightReport {
        try await Self.run(on: .global(qos: .userInitiated)) {
            try Self.callSpace(
                SpaceSessionRequest(sessionID: sessionId),
                as: SpaceInsightReport.self,
                function: "rinse_space_insight_json"
            ) { json in
                json.withCString { rinse_space_insight_json($0) }
            }
        }
    }

    /// 编码请求、调用 C 入口并解码响应。
    ///
    /// 空间响应与旧扫描响应一样不带 `schemaVersion`，因此走无版本解码。
    private static func callSpace<Request: Encodable, Payload: Decodable>(
        _ request: Request,
        as type: Payload.Type,
        function: String,
        invoke: (String) -> UnsafeMutablePointer<CChar>?
    ) throws -> Payload {
        let json = String(decoding: try ContractCodec.encode(request), as: UTF8.self)
        return try take(invoke(json), as: type, from: function, versioned: false)
    }
}

/// 快照查询请求；两个字段都可为空。
private struct SpaceSnapshotsRequest: Encodable {
    let sessionID: String?
    let mountPoint: String?

    private enum CodingKeys: String, CodingKey {
        case sessionID = "session_id"
        case mountPoint = "mount_point"
    }
}
