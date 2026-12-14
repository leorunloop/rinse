import Foundation

/// 空间页一次安全暂存的请求。
package struct SpaceApplyRequest: Encodable, Equatable, Sendable {
    /// 活跃扫描会话 ID。
    package let sessionID: String
    /// 用户勾选的节点 ID；服务端会按父子关系去重并重新校验保护态。
    package let nodeIDs: [UInt32]

    private enum CodingKeys: String, CodingKey {
        case sessionID = "session_id"
        case nodeIDs = "node_ids"
    }

    /// 创建请求。
    package init(sessionID: String, nodeIDs: [UInt32]) {
        self.sessionID = sessionID
        self.nodeIDs = nodeIDs
    }
}

/// 空间页安全暂存执行的结果。
package struct SpaceApplyReport: Decodable, Equatable, Sendable {
    /// 底层清理批次结果；含可供撤销的 `batchID`。
    package let apply: ApplyReport
    /// 清理成功后局部摘除的节点数。
    package let prunedCount: UInt32
    /// 摘除后的根节点聚合物理字节数。
    package let rootAllocBytes: UInt64
    /// 更新后的卷摘要。
    package let volume: SpaceVolumeSummary?

}
