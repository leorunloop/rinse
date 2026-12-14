/// 只读空间透视需要内核提供的能力。
///
/// 这组入口与 1 Hz 系统采样完全独立：扫描会话在后台推进，界面按自己的节奏轮询。
package protocol SpaceEngine: Sendable {
    /// 启动一次空间扫描。
    func startSpaceScan(scope: SpaceScanScope) async throws -> SpaceScanStartResponse

    /// 轮询空间扫描进度。
    func pollSpaceScan(sessionId: String) async throws -> SpaceScanSnapshot

    /// 取消空间扫描。
    func cancelSpaceScan(sessionId: String) async throws -> SpaceScanSnapshot

    /// 查询一层目录子节点。
    func listSpaceChildren(
        sessionId: String,
        nodeId: UInt32,
        sort: SpaceSortBy,
        limit: UInt32
    ) async throws -> SpaceChildrenPage

    /// 查询快捷切片。
    func querySpaceSlice(sessionId: String, query: SpaceSliceQuery) async throws -> SpaceSlicePage

    /// 启动重复文件查重；复用当前空间会话的目录树。
    func startSpaceDuplicates(sessionId: String, minBytes: UInt64) async throws -> SpaceDuplicateSnapshot

    /// 轮询重复文件查重进度。
    func pollSpaceDuplicates(sessionId: String) async throws -> SpaceDuplicateSnapshot

    /// 取消重复文件查重。
    func cancelSpaceDuplicates(sessionId: String) async throws -> SpaceDuplicateSnapshot

    /// 将勾选节点安全移入废纸篓。
    func applySpaceNodes(sessionId: String, nodeIds: [UInt32]) async throws -> SpaceApplyReport

    /// 撤销一次清理批次；空间页复用通用 Journal 回滚。
    func rollback(_ request: RollbackRequest) async throws -> RollbackReport

    /// 释放一个空间扫描会话。
    func freeSpaceSession(sessionId: String) async throws -> SpaceSessionFreeResponse

    /// 查询当前卷的 APFS 本地快照；只读，不包含删除能力。
    func listSpaceSnapshots(
        sessionId: String?,
        mountPoint: String?
    ) async throws -> SpaceSnapshotReport

    /// 查询当前空间会话的启发式诊断摘要。
    func getSpaceInsight(sessionId: String) async throws -> SpaceInsightReport

    /// 对一次空间清理报告做离线复核。
    func reviewClean(scopeLabel: String, report: ApplyReport) async throws -> ApplyReviewAdvice
}

/// 界面需要内核提供的能力。
///
/// 真实实现经由 C ABI 调用 Rust（`RinseBridge` 模块的 `RustEngine`）；测试里换成内存里的假实现。
/// 调用方不用关心线程：实现负责把阻塞的调用挪到后台，并让必须排队的调用排好队。
package protocol RinseEngine: SpaceEngine {
    /// 确认内核与本 App 编译时假定的接口对得上。
    ///
    /// - Throws: 对不上时抛出说明原因的错误；此后不应再调用其他入口。
    func checkCompatibility() throws

    /// 读一次瞬时系统状态：磁盘、内存、完全磁盘访问。`cpu` 恒为 `nil`，也不影响 ``sample()`` 的窗口。
    func status() async throws -> StatusReport

    /// 读一次带 CPU 的系统状态，给按固定节奏轮询的界面用。
    ///
    /// CPU 使用率是「距上一次调用」这段窗口内的：第一次调用、间隔太短或太长时为 `nil`。
    func sample() async throws -> StatusReport

    /// 扫描并裁定，产出清理计划。可能持续数十秒，中途不能取消。
    func scan(_ request: ScanRequest) async throws -> Plan

    /// 执行一次清理：把请求里的项目逐一移入系统废纸篓。
    ///
    /// 内核先落盘 journal 再动文件；落盘失败时整批中止且零文件被改动。
    /// 单条失败不会抛错，而是以 `skipped` / `failed` 出现在返回的 `outcomes` 里。
    func apply(_ request: ApplyRequest) async throws -> ApplyReport

    /// 撤销一个批次：按 journal 逆序把文件放回原路径。
    ///
    /// 原路径若已被应用重建，内核会安全跳过而不覆盖。
    func rollback(_ request: RollbackRequest) async throws -> RollbackReport

    /// 枚举第三方已安装应用。
    ///
    /// - Parameter home: 允许域根。
    /// - Returns: 已安装应用列表。
    /// - Throws: 内核无法读取应用目录时抛出。
    func listInstalledApps(home: String) async throws -> [InstalledApp]

    /// 扫描一个 `.app` 的彻底卸载计划。
    ///
    /// - Parameters:
    ///   - appPath: 目标 `.app` 绝对路径。
    ///   - home: 允许域根。
    /// - Returns: 单应用卸载计划。
    /// - Throws: 目标越出安全域或扫描失败时抛出。
    func scanAppUninstall(appPath: String, home: String) async throws -> UninstallPlanReport

    /// 扫描孤立残留。
    ///
    /// - Parameter home: 允许域根。
    /// - Returns: 孤立残留分组。
    /// - Throws: 扫描失败时抛出。
    func scanOrphanResidues(home: String) async throws -> OrphanScanReport

    /// 执行一次卸载；系统域项会以 `pendingPrivileged` 返回，等待一次性提权。
    func applyUninstall(_ request: UninstallApplyRequest) async throws -> UninstallApplyReport

    /// 合并一次性提权执行结果。
    func recordUninstallPrivileged(_ request: RecordPrivilegedRequest) async throws -> UninstallApplyReport

    /// 撤销一次卸载；系统域项会以 `pendingPrivilegedRestore` 返回。
    func rollbackUninstall(home: String, batchID: String) async throws -> UninstallRollbackReport

    /// 合并 Swift 侧一次性提权放回的系统域回滚结果，写入同一份 journal。
    func recordUninstallPrivilegedRollback(
        _ request: RecordPrivilegedRollbackRequest
    ) async throws -> UninstallRollbackReport

    /// 读取一份内存诊断快照（ABI 5）：系统内存、进程分组与规则层建议。
    func memoryDrainSnapshot() async throws -> MemoryDrainSnapshotReport

    /// 读取用户配置；配置不存在时返回默认值。
    func loadConfig(home: String) async throws -> RinseConfig

    /// 规范化并保存用户配置。
    func saveConfig(home: String, config: RinseConfig) async throws -> RinseConfig

    /// 读取定时扫描产出的待处理摘要；不存在时为 `nil`。
    func loadPendingPlan(home: String) async throws -> PendingPlanSnapshot?

    /// 将待处理摘要标记为已忽略并返回更新后的值。
    func dismissPendingPlan(home: String) async throws -> PendingPlanSnapshot?

}

extension RinseEngine {
    package func loadConfig(home: String) async throws -> RinseConfig {
        RinseConfig.default
    }

    package func saveConfig(home: String, config: RinseConfig) async throws -> RinseConfig {
        config
    }

    package func loadPendingPlan(home: String) async throws -> PendingPlanSnapshot? {
        nil
    }

    package func dismissPendingPlan(home: String) async throws -> PendingPlanSnapshot? {
        nil
    }

}

extension SpaceEngine {
    package func reviewClean(
        scopeLabel: String,
        report: ApplyReport
    ) async throws -> ApplyReviewAdvice {
        ApplyReviewAdvice(policy: "heuristic", headline: "已按安全规则完成复核", suggestions: [])
    }
}
