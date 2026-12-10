import Foundation
import Observation
import RinseContract

/// 一次内存释放执行的诚实前后对比与逐条结果。
package struct MemoryDrainResult: Equatable, Sendable {
    /// 执行前内存。
    package let before: MemoryStat
    /// 执行后内存。
    package let after: MemoryStat
    /// 逐条退出结果。
    package let outcomes: [DrainExitOutcome]

    /// 真实已用内存变化：正数表示下降，负数表示反涨。
    package var usedDeltaBytes: Int64 {
        Int64(clamping: before.usedBytes) - Int64(clamping: after.usedBytes)
    }

    /// 真实压缩内存变化：正数表示下降。
    package var compressedDeltaBytes: Int64 {
        Int64(clamping: before.compressedBytes) - Int64(clamping: after.compressedBytes)
    }

    /// 仅在已用内存确实下降时才给出释放量；持平或反涨一律为 0。
    package var freedUsedBytes: UInt64 {
        usedDeltaBytes > 0 ? UInt64(usedDeltaBytes) : 0
    }

    /// 创建结果。
    package init(before: MemoryStat, after: MemoryStat, outcomes: [DrainExitOutcome]) {
        self.before = before
        self.after = after
        self.outcomes = outcomes
    }
}

/// 内存释放浮层的状态机；与 `AppModel` 的 1 Hz 采样完全隔离。
@MainActor
@Observable
package final class MemoryDrainModel {
    /// 浮层当前阶段。
    package enum Phase: Equatable {
        /// 尚未加载。
        case idle
        /// 正在读取快照。
        case loading
        /// 已就绪，可勾选。
        case ready
        /// 正在温和退出。
        case draining
        /// 已完成，附前后对比。
        case completed(MemoryDrainResult)
        /// 加载或执行失败。
        case failed(String)
    }

    /// 已加载的完整快照。
    package private(set) var snapshot: MemoryDrainSnapshotReport?
    /// 运行中应用的可观测占用。
    package private(set) var occupancy: [Int32: RunningAppOccupancy] = [:]
    /// 当前勾选的分组 ID。
    package private(set) var selectedGroupIDs: Set<String> = []
    /// 当前阶段。
    package private(set) var phase: Phase = .idle
    /// 执行完成后的回调；由 `AppModel` 接到系统读数刷新。
    package var onCompleted: (@MainActor () async -> Void)?

    private let engine: any RinseEngine
    private let system: any MemoryDrainSystemService
    /// 最小可推荐足迹：100 MB。
    private static let minRecommendedBytes: UInt64 = 100 * 1024 * 1024
    /// 推荐时的 CPU 上限。
    private static let highCPUPercent = 5.0

    package init(engine: any RinseEngine, system: any MemoryDrainSystemService) {
        self.engine = engine
        self.system = system
    }

    /// 加载一份静态快照；打开浮层时调用一次。
    package func load() async {
        phase = .loading
        do {
            let report = try await engine.memoryDrainSnapshot()
            snapshot = report
            occupancy = system.probeRunningApps()
            selectedGroupIDs = []
            phase = .ready
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    /// 推荐释放：无窗口后台的 `.app`，且体积、CPU、I/O 都满足门槛。
    package var recommendedGroups: [MemoryProcessGroup] {
        guard let snapshot else { return [] }
        return snapshot.groups.filter { group in
            guard group.kind == .appBundle, !group.protected, !group.diskIoActive,
                group.cpuPercent < Self.highCPUPercent,
                group.footprintBytes >= Self.minRecommendedBytes,
                let state = occupancyState(for: group)
            else { return false }
            return state.isRegularApp && !state.isActiveFrontmost
                && (!state.hasVisibleWindow || state.isHidden)
        }
    }

    /// 使用中的 `.app`：有窗口、前台、高 CPU 或高 I/O，默认不勾。
    package var optionalGroups: [MemoryProcessGroup] {
        guard let snapshot else { return [] }
        let recommendedIDs = Set(recommendedGroups.map(\.id))
        return snapshot.groups.filter { group in
            group.kind == .appBundle && !group.protected && !recommendedIDs.contains(group.id)
        }
    }

    /// 系统关键进程：只读展示，禁止勾选。
    package var protectedGroups: [MemoryProcessGroup] {
        snapshot?.groups.filter(\.protected) ?? []
    }

    /// 当前勾选的分组。
    package var selectedGroups: [MemoryProcessGroup] {
        guard let snapshot else { return [] }
        return snapshot.groups.filter { selectedGroupIDs.contains($0.id) && !$0.protected }
    }

    /// 勾选分组的总足迹。
    package var selectedFootprintBytes: UInt64 {
        selectedGroups.reduce(0) { $0.saturatingAdd($1.footprintBytes) }
    }

    /// 某个分组是否被勾选。
    package func isSelected(_ group: MemoryProcessGroup) -> Bool {
        selectedGroupIDs.contains(group.id)
    }

    /// 切换勾选；受保护分组硬拦截。
    package func toggleSelection(_ group: MemoryProcessGroup) {
        guard !group.protected, group.kind == .appBundle else { return }
        if selectedGroupIDs.contains(group.id) {
            selectedGroupIDs.remove(group.id)
        } else {
            selectedGroupIDs.insert(group.id)
        }
    }

    /// 全选推荐组。
    package func selectAllRecommended() {
        selectedGroupIDs.formUnion(recommendedGroups.map(\.id))
    }

    /// 只取消推荐组的勾选，保留用户手动勾选的使用中应用。
    package func deselectAllRecommended() {
        selectedGroupIDs.subtract(recommendedGroups.map(\.id))
    }

    /// 取消当前全部勾选。
    package func clearSelection() {
        selectedGroupIDs.removeAll()
    }

    /// 可选组的原因标签：优先说明为什么不是推荐。
    package func optionalReason(for group: MemoryProcessGroup) -> String {
        guard let state = occupancyState(for: group) else { return "后台驻留" }
        if state.isActiveFrontmost { return "当前前台" }
        if group.cpuPercent >= Self.highCPUPercent { return "高占用活跃中" }
        if group.diskIoActive { return "磁盘 I/O 活跃中" }
        if state.hasVisibleWindow { return "有打开窗口" }
        if !state.isRegularApp { return "非桌面应用" }
        return "手动可选"
    }

    /// 按 PID / Bundle ID 融合运行中应用状态。
    package func occupancyState(for group: MemoryProcessGroup) -> RunningAppOccupancy? {
        if let byPID = occupancy[group.primaryPID] { return byPID }
        guard let bundleID = group.bundleID else { return nil }
        return occupancy.values.first { $0.bundleID == bundleID }
    }

    /// 温和退出当前勾选的应用，并在 500 ms 后重新采集内存。
    package func executeDrain() async {
        guard phase == .ready, let snapshot, !selectedGroups.isEmpty else { return }
        let before = snapshot.memory
        phase = .draining
        let targets = selectedGroups.map { group in
            DrainQuitTarget(
                groupID: group.id,
                name: group.name,
                primaryPID: group.primaryPID,
                bundleID: group.bundleID,
                footprintBytes: group.footprintBytes
            )
        }
        let outcomes = await system.gentlyTerminateApps(targets, timeout: .seconds(4))
        try? await Task.sleep(for: .milliseconds(500))
        do {
            let after = try await engine.status()
            let result = MemoryDrainResult(before: before, after: after.memory, outcomes: outcomes)
            phase = .completed(result)
            CompletionChime.playIfEnabled()
            await onCompleted?()
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    /// 激活一个应用，供结果页「切过去查看」使用。
    package func activateApp(pid: Int32, bundleID: String?) {
        system.activateApp(pid: pid, bundleID: bundleID)
    }

    /// 重新加载，供结果页「重新检查」使用。
    package func reload() async {
        await load()
    }
}

private extension UInt64 {
    /// 饱和加法，避免选择合计溢出。
    func saturatingAdd(_ other: UInt64) -> UInt64 {
        let (sum, overflow) = addingReportingOverflow(other)
        return overflow ? .max : sum
    }
}
