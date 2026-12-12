import Foundation
import Observation
import RinseContract

/// 按宿主应用聚合后的可重置后台进程组。
package struct SubprocessGroup: Identifiable, Equatable, Sendable {
    /// 聚合键：宿主 `.app` 路径、宿主名，或独立进程的 PID 键。
    package let id: String
    /// 列表主行展示的宿主名；独立进程为进程名。
    package let displayName: String
    /// 宿主 `.app` 路径；独立进程为 `nil`。
    package let bundlePath: String?
    /// 组内子进程，按足迹降序、PID 升序排列。
    package let targets: [SubprocessResetTarget]
    /// 组内全部子进程的足迹合计。
    package let totalFootprintBytes: UInt64

    /// 创建宿主应用分组。
    package init(
        id: String,
        displayName: String,
        bundlePath: String?,
        targets: [SubprocessResetTarget],
        totalFootprintBytes: UInt64
    ) {
        self.id = id
        self.displayName = displayName
        self.bundlePath = bundlePath
        self.targets = targets
        self.totalFootprintBytes = totalFootprintBytes
    }
}

/// 一次无损缓存回收的诚实前后对比。
package struct MemoryDrainResult: Equatable, Sendable {
    /// 执行前内存。
    package let before: MemoryStat
    /// 执行后内存。
    package let after: MemoryStat
    /// 系统缓存软回收结果。
    package let cacheReclaimStatus: SystemCacheReclaimStatus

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

    /// 文件缓存变化：正数表示回收，负数表示回升。
    package var fileCacheDeltaBytes: Int64 {
        Int64(clamping: before.fileCacheBytes) - Int64(clamping: after.fileCacheBytes)
    }

    /// 创建结果。
    package init(
        before: MemoryStat,
        after: MemoryStat,
        cacheReclaimStatus: SystemCacheReclaimStatus
    ) {
        self.before = before
        self.after = after
        self.cacheReclaimStatus = cacheReclaimStatus
    }
}

/// 内存释放子页的状态机；与 `AppModel` 的 1 Hz 采样完全隔离。
@MainActor
@Observable
package final class MemoryDrainModel {
    /// 子页当前阶段。
    package enum Phase: Equatable {
        /// 尚未加载。
        case idle
        /// 正在读取快照。
        case loading
        /// 已就绪，可回收缓存。
        case ready
        /// 正在回收系统可丢弃缓存。
        case draining
        /// 加载或执行失败。
        case failed(String)
    }

    /// 已加载的完整快照。
    package private(set) var snapshot: MemoryDrainSnapshotReport?
    /// 正在重置的子进程 PID；`nil` 表示空闲。
    package private(set) var resettingPID: Int32?
    /// 正在批量重置的子进程组 ID；`nil` 表示空闲。
    package private(set) var resettingGroupID: String?
    /// 子进程重置后的轻量状态提示。
    package private(set) var resetNotice: String?
    /// 当前阶段。
    package private(set) var phase: Phase = .idle
    /// 最近一次缓存回收的可关闭前后对比；未回收或已关闭时为 `nil`。
    package private(set) var lastDrainResult: MemoryDrainResult?
    /// 普通 `.app` 的只读参考排行，不含受保护进程。
    package private(set) var appGroups: [MemoryProcessGroup] = []
    /// 系统关键进程；只读展示。
    package private(set) var protectedGroups: [MemoryProcessGroup] = []
    /// 可单独重置的膨胀子进程与独立后台服务。
    package private(set) var resettableSubprocesses: [SubprocessResetTarget] = []
    /// 可重置子进程按宿主应用聚合后的分组。
    package private(set) var subprocessGroups: [SubprocessGroup] = []
    /// 执行完成后的回调；由 `AppModel` 接到系统读数刷新。
    package var onCompleted: (@MainActor () async -> Void)?

    private let engine: any RinseEngine
    private let system: any MemoryDrainSystemService
    /// 独立后台服务进入「膨胀子进程」清单的最小足迹：256 MB。
    private static let minStandaloneResetBytes: UInt64 = 256 * 1024 * 1024

    package init(engine: any RinseEngine, system: any MemoryDrainSystemService) {
        self.engine = engine
        self.system = system
    }

    /// 加载一份静态快照；打开子页时调用一次。
    package func load() async {
        guard !isBusy else { return }
        phase = .loading
        lastDrainResult = nil
        resetNotice = nil
        do {
            applySnapshot(try await engine.memoryDrainSnapshot())
            phase = .ready
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    /// 是否有正在进行的缓存回收、子进程重置或批量重置。
    package var isBusy: Bool {
        phase == .draining || resettingPID != nil || resettingGroupID != nil
    }

    /// 当前是否可以执行无损缓存回收。
    package var canReclaimCaches: Bool {
        phase == .ready && !isBusy
    }

    /// 关闭子进程重置后的状态提示。
    package func dismissResetNotice() {
        resetNotice = nil
    }

    /// 关闭最近一次缓存回收结果横幅。
    package func dismissDrainResult() {
        lastDrainResult = nil
    }

    /// 一键回收应用与系统可丢弃缓存，静默刷新快照并保留原位对比。
    package func reclaimCaches() async {
        guard canReclaimCaches, let snapshot else { return }
        let before = snapshot.memory
        lastDrainResult = nil
        resetNotice = nil
        phase = .draining

        let status = await system.reclaimSystemCaches()
        if status == .cancelled {
            phase = .ready
            resetNotice = "已取消管理员授权，未清理缓存。"
            return
        }
        try? await Task.sleep(for: .milliseconds(500))

        do {
            let refreshed = try await engine.memoryDrainSnapshot()
            applySnapshot(refreshed)
            lastDrainResult = MemoryDrainResult(
                before: before,
                after: refreshed.memory,
                cacheReclaimStatus: status
            )
            resetNotice = nil
            phase = .ready
            if status == .succeeded {
                CompletionChime.playIfEnabled()
            }
            await onCompleted?()
        } catch {
            phase = .ready
            lastDrainResult = nil
            resetNotice = "缓存回收已完成，但刷新快照失败：\(error.localizedDescription)"
            await onCompleted?()
        }
    }

    /// 重置一个无 UI 子进程；成功后原位静默刷新，不打断当前内容。
    package func resetSubprocess(_ target: SubprocessResetTarget) async {
        guard phase == .ready, !isBusy else { return }
        resettingPID = target.pid
        lastDrainResult = nil
        resetNotice = nil
        defer { resettingPID = nil }
        let status = await system.resetSubprocess(pid: target.pid)

        switch status {
        case .terminated, .alreadyExited:
            try? await Task.sleep(for: .milliseconds(500))
            guard phase == .ready else { return }
            do {
                applySnapshot(try await engine.memoryDrainSnapshot())
                lastDrainResult = nil
                resetNotice = "已重置 \(target.name)，内存读数已刷新。"
                await onCompleted?()
            } catch {
                lastDrainResult = nil
                resetNotice =
                    "已重置 \(target.name)，但刷新快照失败：\(error.localizedDescription)"
            }
        case .failed(let reason):
            lastDrainResult = nil
            resetNotice = "重置 \(target.name) 失败：\(reason)"
        }
    }

    /// 批量重置一个宿主应用下的膨胀子进程；单条失败不阻断其余条目。
    package func resetSubprocessGroup(_ group: SubprocessGroup) async {
        guard phase == .ready, !isBusy, !group.targets.isEmpty else { return }

        resettingGroupID = group.id
        lastDrainResult = nil
        resetNotice = nil
        defer { resettingGroupID = nil }

        var succeeded = 0
        var failed = 0
        for target in group.targets {
            switch await system.resetSubprocess(pid: target.pid) {
            case .terminated, .alreadyExited:
                succeeded += 1
            case .failed:
                failed += 1
            }
        }

        guard succeeded > 0 else {
            resetNotice = "重置 \(group.displayName) 的后台进程失败。"
            return
        }

        try? await Task.sleep(for: .milliseconds(500))
        guard phase == .ready else { return }

        do {
            applySnapshot(try await engine.memoryDrainSnapshot())
            if failed == 0 {
                resetNotice =
                    "已重置 \(group.displayName) 的 \(group.targets.count) 个后台进程，内存读数已刷新。"
            } else {
                resetNotice =
                    "已重置 \(group.displayName) 的 \(succeeded)/\(group.targets.count) 个后台进程，"
                    + "\(failed) 个失败。"
            }
            await onCompleted?()
        } catch {
            if failed == 0 {
                resetNotice =
                    "已重置 \(group.displayName) 的后台进程，但刷新快照失败："
                    + error.localizedDescription
            } else {
                resetNotice =
                    "已重置 \(group.displayName) 的 \(succeeded)/\(group.targets.count) 个后台进程，"
                    + "\(failed) 个失败；刷新快照失败：\(error.localizedDescription)"
            }
        }
    }

    private func applySnapshot(_ report: MemoryDrainSnapshotReport) {
        snapshot = report
        appGroups = report.groups.filter { $0.kind == .appBundle && !$0.protected }
        protectedGroups = report.groups.filter(\.protected)
        resettableSubprocesses = makeResettableSubprocesses()
        subprocessGroups = makeSubprocessGroups()
    }

    private func makeResettableSubprocesses() -> [SubprocessResetTarget] {
        guard let snapshot else { return [] }
        var byPID: [Int32: SubprocessResetTarget] = [:]

        for group in snapshot.groups where !group.protected {
            if group.kind == .appBundle {
                for child in group.children where child.resettableSubprocess {
                    byPID[child.pid] = SubprocessResetTarget(
                        id: "pid:\(child.pid)",
                        pid: child.pid,
                        name: child.name,
                        parentName: group.name,
                        parentBundlePath: group.bundlePath,
                        footprintBytes: child.footprintBytes
                    )
                }
            } else if group.kind == .standaloneProcess,
                group.footprintBytes >= Self.minStandaloneResetBytes
            {
                let childrenBytes = group.children.reduce(UInt64(0)) {
                    $0.saturatingAdd($1.footprintBytes)
                }
                let primaryBytes =
                    group.footprintBytes >= childrenBytes
                    ? group.footprintBytes - childrenBytes
                    : group.footprintBytes
                if primaryBytes >= Self.minStandaloneResetBytes {
                    byPID[group.primaryPID] = SubprocessResetTarget(
                        id: "pid:\(group.primaryPID)",
                        pid: group.primaryPID,
                        name: group.name,
                        parentName: nil,
                        parentBundlePath: nil,
                        footprintBytes: primaryBytes
                    )
                }
                for child in group.children
                where child.footprintBytes >= Self.minStandaloneResetBytes {
                    byPID[child.pid] = SubprocessResetTarget(
                        id: "pid:\(child.pid)",
                        pid: child.pid,
                        name: child.name,
                        parentName: nil,
                        parentBundlePath: nil,
                        footprintBytes: child.footprintBytes
                    )
                }
            }
        }

        return byPID.values.sorted { lhs, rhs in
            if lhs.footprintBytes != rhs.footprintBytes {
                return lhs.footprintBytes > rhs.footprintBytes
            }
            return lhs.pid < rhs.pid
        }
    }

    private func makeSubprocessGroups() -> [SubprocessGroup] {
        var buckets: [String: [SubprocessResetTarget]] = [:]
        for target in resettableSubprocesses {
            let key = target.parentBundlePath ?? target.parentName ?? "pid:\(target.pid)"
            buckets[key, default: []].append(target)
        }

        return buckets.map { key, targets in
            let sorted = targets.sorted { lhs, rhs in
                if lhs.footprintBytes != rhs.footprintBytes {
                    return lhs.footprintBytes > rhs.footprintBytes
                }
                return lhs.pid < rhs.pid
            }
            let total = sorted.reduce(UInt64(0)) { $0.saturatingAdd($1.footprintBytes) }
            return SubprocessGroup(
                id: key,
                displayName: sorted[0].parentName ?? sorted[0].name,
                bundlePath: sorted[0].parentBundlePath,
                targets: sorted,
                totalFootprintBytes: total
            )
        }
        .sorted { lhs, rhs in
            if lhs.totalFootprintBytes != rhs.totalFootprintBytes {
                return lhs.totalFootprintBytes > rhs.totalFootprintBytes
            }
            return lhs.id < rhs.id
        }
    }

    /// 重新加载，供结果页「重新检查」使用。
    package func reload() async {
        await load()
    }
}

private extension UInt64 {
    /// 饱和加法，避免合计溢出。
    func saturatingAdd(_ other: UInt64) -> UInt64 {
        let (sum, overflow) = addingReportingOverflow(other)
        return overflow ? .max : sum
    }
}
