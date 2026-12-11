import Foundation

/// 一个运行中应用的可观测占用状态（零录屏权限）。
package struct RunningAppOccupancy: Sendable, Equatable {
    /// 进程号。
    package let pid: Int32
    /// Bundle ID。
    package let bundleID: String?
    /// 是否为 `.regular` 桌面应用。
    package let isRegularApp: Bool
    /// 是否为当前前台应用。
    package let isActiveFrontmost: Bool
    /// 是否已隐藏。
    package let isHidden: Bool
    /// 是否存在可见标准窗口（不读取窗口标题）。
    package let hasVisibleWindow: Bool

    /// 创建状态。
    package init(
        pid: Int32,
        bundleID: String?,
        isRegularApp: Bool,
        isActiveFrontmost: Bool,
        isHidden: Bool,
        hasVisibleWindow: Bool
    ) {
        self.pid = pid
        self.bundleID = bundleID
        self.isRegularApp = isRegularApp
        self.isActiveFrontmost = isActiveFrontmost
        self.isHidden = isHidden
        self.hasVisibleWindow = hasVisibleWindow
    }
}

/// 一个待温和退出的应用目标。
package struct DrainQuitTarget: Sendable, Equatable {
    /// 所属分组 ID。
    package let groupID: String
    /// 应用名。
    package let name: String
    /// 主进程 PID。
    package let primaryPID: Int32
    /// Bundle ID。
    package let bundleID: String?
    /// 释放前足迹。
    package let footprintBytes: UInt64

    /// 创建目标。
    package init(
        groupID: String,
        name: String,
        primaryPID: Int32,
        bundleID: String?,
        footprintBytes: UInt64
    ) {
        self.groupID = groupID
        self.name = name
        self.primaryPID = primaryPID
        self.bundleID = bundleID
        self.footprintBytes = footprintBytes
    }
}

/// 一个目标的温和退出结果。
package enum DrainExitStatus: Sendable, Equatable {
    /// 已正常退出。
    case exited
    /// 超时仍存活，大概率在等保存，已跳过。
    case waitingForSave
    /// 目标一开始就不存在。
    case alreadyExited
    /// 退出失败，附原因。
    case failed(String)
}

/// 逐条退出结果。
package struct DrainExitOutcome: Identifiable, Sendable, Equatable {
    /// 对应 `groupID`。
    package let id: String
    /// 应用名。
    package let name: String
    /// 主进程 PID。
    package let primaryPID: Int32
    /// Bundle ID。
    package let bundleID: String?
    /// 释放前足迹。
    package let footprintBytes: UInt64
    /// 退出状态。
    package let status: DrainExitStatus

    /// 创建结果。
    package init(
        id: String,
        name: String,
        primaryPID: Int32,
        bundleID: String?,
        footprintBytes: UInt64,
        status: DrainExitStatus
    ) {
        self.id = id
        self.name = name
        self.primaryPID = primaryPID
        self.bundleID = bundleID
        self.footprintBytes = footprintBytes
        self.status = status
    }
}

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
    /// 物理内存足迹。
    package let footprintBytes: UInt64

    /// 创建目标。
    package init(
        id: String,
        pid: Int32,
        name: String,
        parentName: String?,
        footprintBytes: UInt64
    ) {
        self.id = id
        self.pid = pid
        self.name = name
        self.parentName = parentName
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
    /// 枚举当前运行应用及窗口占用。
    func probeRunningApps() -> [Int32: RunningAppOccupancy]

    /// 温和退出目标应用，等待超时后跳过（绝不强杀）。
    func gentlyTerminateApps(
        _ targets: [DrainQuitTarget],
        timeout: Duration
    ) async -> [DrainExitOutcome]

    /// 激活应用，供「切过去查看」使用。
    func activateApp(pid: Int32, bundleID: String?)

    /// 结束一个无 UI 子进程；先 SIGTERM，超时后再 SIGKILL。
    func resetSubprocess(pid: Int32) async -> SubprocessResetStatus

    /// 经一次管理员授权执行固定的系统缓存软回收脚本。
    func reclaimSystemCaches() async -> SystemCacheReclaimStatus
}

/// 默认空实现：既有 `AppModel(engine: FakeEngine())` 测试无需改动。
package struct NoopMemoryDrainSystemService: MemoryDrainSystemService {
    /// 创建空实现。
    package init() {}

    /// 不探测任何应用。
    package func probeRunningApps() -> [Int32: RunningAppOccupancy] { [:] }

    /// 不退出任何应用。
    package func gentlyTerminateApps(
        _ targets: [DrainQuitTarget],
        timeout: Duration
    ) async -> [DrainExitOutcome] {
        []
    }

    /// 不激活任何应用。
    package func activateApp(pid: Int32, bundleID: String?) {}

    /// 空实现没有真实进程可结束。
    package func resetSubprocess(pid: Int32) async -> SubprocessResetStatus {
        .failed("系统服务不可用")
    }

    /// 空实现不执行系统缓存回收。
    package func reclaimSystemCaches() async -> SystemCacheReclaimStatus {
        .failed("系统服务不可用")
    }
}
