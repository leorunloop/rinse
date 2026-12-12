import Foundation

/// 一个可单独重置的膨胀子进程或独立后台服务。
package struct SubprocessResetTarget: Identifiable, Equatable, Sendable {
    /// 稳定 ID，格式为 `pid:<数字>`。
    package let id: String
    /// 进程号。
    package let pid: Int32
    /// 展示名。
    package let name: String
    /// 所属主应用名；独立进程为 `nil`。
    package let parentName: String?
    /// 所属主应用的 `.app` 路径；独立进程为 `nil`。
    package let parentBundlePath: String?
    /// 物理内存足迹。
    package let footprintBytes: UInt64

    /// 创建目标。
    package init(
        id: String,
        pid: Int32,
        name: String,
        parentName: String?,
        parentBundlePath: String? = nil,
        footprintBytes: UInt64
    ) {
        self.id = id
        self.pid = pid
        self.name = name
        self.parentName = parentName
        self.parentBundlePath = parentBundlePath
        self.footprintBytes = footprintBytes
    }
}

/// 单个子进程重置结果。
package enum SubprocessResetStatus: Equatable, Sendable {
    /// 已结束。
    case terminated
    /// 开始时已经退出。
    case alreadyExited
    /// 失败，附原因。
    case failed(String)
}

/// 系统缓存软回收结果。
package enum SystemCacheReclaimStatus: Equatable, Sendable {
    /// 三步脚本执行完成。
    case succeeded
    /// 用户取消了管理员授权。
    case cancelled
    /// 执行失败，附原因。
    case failed(String)
}

/// 内存释放 UI 需要的系统动作边界。
package protocol MemoryDrainSystemService: Sendable {
    /// 结束一个无 UI 子进程；先 SIGTERM，超时后再 SIGKILL。
    func resetSubprocess(pid: Int32) async -> SubprocessResetStatus

    /// 经一次管理员授权执行固定的系统缓存软回收脚本。
    func reclaimSystemCaches() async -> SystemCacheReclaimStatus
}

/// 默认空实现：既有 `AppModel(engine: FakeEngine())` 测试无需改动。
package struct NoopMemoryDrainSystemService: MemoryDrainSystemService {
    /// 创建空实现。
    package init() {}

    /// 空实现没有真实进程可结束。
    package func resetSubprocess(pid: Int32) async -> SubprocessResetStatus {
        .failed("系统服务不可用")
    }

    /// 空实现不执行系统缓存回收。
    package func reclaimSystemCaches() async -> SystemCacheReclaimStatus {
        .failed("系统服务不可用")
    }
}
