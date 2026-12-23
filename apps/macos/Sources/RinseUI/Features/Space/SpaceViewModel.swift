import Foundation
import Observation
import RinseContract

/// 空间透视的只读状态机：会话、轮询、目录钻取与切片查询都在这里。
///
/// 它不读 `AppModel` 的 1 Hz 遥测字段，扫描进度只由自己的轮询任务推进。
@MainActor
@Observable
package final class SpaceViewModel {
    /// 页面状态。
    package private(set) var phase: Phase = .intro
    /// 最近一次扫描快照。
    package private(set) var snapshot: SpaceScanSnapshot?
    /// 当前扫描进度。
    package private(set) var progress: SpaceScanProgress?
    /// 当前列表项。
    package private(set) var entries: [SpaceEntry] = []
    /// 当前目录面包屑；切片视角为空。
    package private(set) var breadcrumbs: [SpaceBreadcrumbItem] = []
    /// 当前列表的物理字节总数。
    package private(set) var totalAllocBytes: UInt64 = 0
    /// 当前列表的匹配项总数。
    package private(set) var totalCount: UInt32 = 0
    /// 当前高亮行。
    package var selectedEntryID: UInt32?
    /// 当前是否在扫描。
    package private(set) var isScanning = false
    /// 当前是否在查询目录或切片。
    package private(set) var isQuerying = false
    /// 最近一次失败说明。
    package var errorMessage: String?
    /// 暂存队列；永远零默认勾选。
    package var stagedEntries: [UInt32: SpaceEntry] = [:]
    /// 是否展示二次确认清单。
    package var isShowingConfirmSheet = false
    /// 是否正在执行暂存清理。
    package var isApplying = false
    /// 最近一次清理结果；撤销横幅据此展示。
    package var lastApplyReport: SpaceApplyReport?
    /// 最近一次撤销结果。
    package var lastRollbackReport: RollbackReport?
    /// 最近一次清理后的离线复核建议。
    package var lastReview: ApplyReviewAdvice?
    /// 当前扫描范围。
    package private(set) var scope: SpaceScanScope = .home
    /// 当前视角。
    package var mode: Mode = .directory
    /// 本次扫描的目标视角；扫描中顶栏据此区分「扫描目录」与「查找类目」。
    package private(set) var scanTargetMode: Mode = .directory
    /// 当前排序。
    package var sort: SpaceSortBy = .allocBytesDesc
    /// 大文件门槛。
    package var largeFileThreshold: UInt64 = 100_000_000
    /// 久未变动门槛。
    package var staleDays: UInt32 = 180
    /// 重复文件查重门槛。
    package var duplicateMinBytes: UInt64 = 1_000_000
    /// 最近一次查重快照。
    package var duplicateSnapshot: SpaceDuplicateSnapshot?
    /// 最近一次启发式空间诊断。
    package var insightReport: SpaceInsightReport?
    /// 当前卷的 APFS 本地快照。
    package var snapshotReport: SpaceSnapshotReport?
    /// 是否正在刷新快照。
    package var isLoadingSnapshots = false
    /// 是否展示本地快照弹窗。
    package var isShowingSnapshotsSheet = false
    /// 本次扫描的起始时刻；水线丝绸动效据此稳定驱动相位，避免进度刷新重置。
    package private(set) var scanStartedAt: Date?
    /// 空间首页 6 个常用目录的顶层项数缓存；避免每次切回空间页重复扫描并闪动。
    package var quickDirectoryItemCounts: [String: Int] = [:]
    /// 空间透视内嵌的 AI 判别协调器。
    package let ai = SpaceAIController()

    /// 扫描状态变化回调；AppModel 用它点亮顶栏呼吸点。
    @ObservationIgnored package var onScanningChanged: ((Bool) -> Void)?
    /// 受保护目录的引导回调。
    @ObservationIgnored package var onGuide: ((SpaceGuideTarget) -> Void)?
    /// 清理或撤销成功后的回调；AppModel 用它刷新首页磁盘读数并播放完成音。
    @ObservationIgnored package var onMutated: (() async -> Void)?

    /// 空间后端；拆分扩展共用。
    @ObservationIgnored package let engine: any SpaceEngine
    @ObservationIgnored package private(set) var sessionID: String?
    @ObservationIgnored private var requestGeneration = 0
    @ObservationIgnored private var scanGeneration = 0
    @ObservationIgnored private var scanTask: Task<Void, Never>?
    @ObservationIgnored private var lastDirectoryID: UInt32?
    /// 查重轮询任务句柄。
    @ObservationIgnored package var duplicateTask: Task<Void, Never>?
    /// 查重请求代次，防止旧轮询覆盖新结果。
    @ObservationIgnored package var duplicateGeneration: UInt64 = 0
    @ObservationIgnored private static let pollInterval: Duration = .milliseconds(140)
    @ObservationIgnored private static let pageLimit: UInt32 = 200

    /// 创建一个空间状态机。
    package init(engine: any SpaceEngine) {
        self.engine = engine
    }

    /// 用清理报告的新卷摘要替换当前快照。
    package func adoptSnapshot(_ next: SpaceScanSnapshot) {
        snapshot = next
    }

    /// 当前目录节点 ID。
    private var currentDirectoryID: UInt32? {
        lastDirectoryID ?? snapshot?.rootID
    }

    /// 当前所在目录节点 ID；切片视角下为 `nil`。
    package var currentDirectoryNodeID: UInt32? { currentDirectoryID }

    /// 开始扫描；已有会话会先释放。
    ///
    /// `initialMode` 决定扫描完成后的落点：`.directory` 加载根目录树，
    /// 切片视角直接切到该视角并查询，`.duplicates` 直接进入查重。
    package func startScan(scope: SpaceScanScope? = nil, initialMode: Mode = .directory) async {
        if let scope {
            self.scope = scope
        }
        scanTargetMode = initialMode
        scanStartedAt = Date()
        scanGeneration += 1
        let generation = scanGeneration
        scanTask?.cancel()
        scanTask = nil
        let previousSession = sessionID
        sessionID = nil
        setScanning(false)
        resetForScan()
        if let previousSession {
            _ = try? await engine.cancelSpaceScan(sessionId: previousSession)
            guard isCurrent(generation) else {
                _ = try? await engine.freeSpaceSession(sessionId: previousSession)
                return
            }
            _ = try? await engine.freeSpaceSession(sessionId: previousSession)
            guard isCurrent(generation) else { return }
        }
        guard isCurrent(generation) else { return }
        setScanning(true)
        let task = Task { await self.runScan(generation: generation, initialMode: initialMode) }
        scanTask = task
        await task.value
        guard isCurrent(generation) else { return }
        scanTask = nil
    }

    /// 取消当前扫描并释放会话。
    package func cancelScan() async {
        scanGeneration += 1
        scanTask?.cancel()
        scanTask = nil
        let cancelledSession = sessionID
        sessionID = nil
        setScanning(false)
        phase = .intro
        scanTargetMode = .directory
        progress = nil
        errorMessage = nil
        resetDuplicateState()
        resetInsightState()
        guard let cancelledSession else { return }
        _ = try? await engine.cancelSpaceScan(sessionId: cancelledSession)
        _ = try? await engine.freeSpaceSession(sessionId: cancelledSession)
    }

    /// 重试当前扫描范围与目标视角。
    package func retryScan() async {
        await startScan(scope: scope, initialMode: scanTargetMode)
    }

    /// 按当前范围重新扫描，并保留当前所在视角。
    package func rescan() async {
        await startScan(scope: scope, initialMode: mode)
    }

    /// 回到首次引导态：同一帧先切换 UI 状态，再于后台释放旧会话。
    package func resetToIntro() async {
        scanGeneration += 1
        scanTask?.cancel()
        scanTask = nil
        scanStartedAt = nil
        let previousSession = sessionID
        sessionID = nil
        phase = .intro
        scanTargetMode = .directory
        errorMessage = nil
        progress = nil
        snapshot = nil
        entries = []
        breadcrumbs = []
        selectedEntryID = nil
        lastDirectoryID = nil
        isQuerying = false
        setScanning(false)
        resetDuplicateState()
        resetInsightState()
        resetStaging()
        ai.clearSessionCache()
        guard let previousSession else { return }
        _ = try? await engine.freeSpaceSession(sessionId: previousSession)
    }

    /// 释放当前会话；重扫、取消和退出时使用。
    package func releaseSession() async {
        guard let sessionID else { return }
        self.sessionID = nil
        resetDuplicateState()
        resetInsightState()
        ai.clearSessionCache()
        _ = try? await engine.freeSpaceSession(sessionId: sessionID)
    }

    /// 切换视角；目录视角回当前节点，切片视角直接查询内存会话。
    package func selectMode(_ next: Mode) async {
        guard mode != next else { return }
        mode = next
        selectedEntryID = nil
        await reloadCurrentView()
    }

    /// 切换排序。
    package func selectSort(_ next: SpaceSortBy) async {
        guard sort != next else { return }
        sort = next
        await reloadCurrentView()
    }

    /// 切换大文件门槛。
    package func selectLargeFileThreshold(_ bytes: UInt64) async {
        guard largeFileThreshold != bytes else { return }
        largeFileThreshold = bytes
        if mode == .largeFiles {
            await loadSlice()
        }
    }

    /// 切换久未变动门槛。
    package func selectStaleDays(_ days: UInt32) async {
        guard staleDays != days else { return }
        staleDays = days
        if mode == .staleFiles {
            await loadSlice()
        }
    }

    /// 空结果时放宽一档门槛。
    package func relaxThreshold() async {
        switch mode {
        case .largeFiles:
            if largeFileThreshold > 500_000_000 {
                await selectLargeFileThreshold(500_000_000)
            } else if largeFileThreshold > 100_000_000 {
                await selectLargeFileThreshold(100_000_000)
            }
        case .staleFiles:
            if staleDays > 180 {
                await selectStaleDays(180)
            } else if staleDays > 90 {
                await selectStaleDays(90)
            }
        case .duplicates:
            if duplicateMinBytes > 100_000_000 {
                await selectDuplicateMinBytes(100_000_000)
            } else if duplicateMinBytes > 10_000_000 {
                await selectDuplicateMinBytes(10_000_000)
            } else if duplicateMinBytes > 1_000_000 {
                await selectDuplicateMinBytes(1_000_000)
            }
        case .directory, .installersArchives, .buildArtifacts, .mediaProjects, .modelImages:
            break
        }
    }

    /// 当前活跃空间会话 ID；供同模块的暂存扩展使用。
    package var activeSessionID: String? { sessionID }

    /// 重新查询当前视角。
    package func reloadCurrentView() async {
        guard phase == .browsing, let sessionID else { return }
        if isDirectoryMode {
            guard let nodeID = currentDirectoryID else { return }
            await loadChildren(sessionID: sessionID, nodeID: nodeID)
        } else if mode == .duplicates {
            await ensureDuplicates()
        } else {
            await loadSlice()
        }
    }

    private func runScan(generation: Int, initialMode: Mode) async {
        let requestedScope = scope
        do {
            let response = try await engine.startSpaceScan(scope: requestedScope)
            guard isCurrent(generation) else {
                _ = try? await engine.freeSpaceSession(sessionId: response.sessionID)
                return
            }
            sessionID = response.sessionID
            await poll(sessionID: response.sessionID, generation: generation, initialMode: initialMode)
        } catch {
            guard isCurrent(generation) else { return }
            fail(error)
        }
    }

    private func isCurrent(_ generation: Int) -> Bool { generation == scanGeneration && !Task.isCancelled }

    private func poll(sessionID: String, generation: Int, initialMode: Mode) async {
        while isCurrent(generation), self.sessionID == sessionID {
            do {
                let next = try await engine.pollSpaceScan(sessionId: sessionID)
                guard isCurrent(generation), self.sessionID == sessionID else { return }
                apply(next)
                switch next.status {
                case .completed:
                    setScanning(false)
                    phase = .browsing
                    if isCurrent(generation), self.sessionID == sessionID {
                        await enterBrowsing(initialMode: initialMode, sessionID: sessionID)
                    }
                    return
                case .failed:
                    fail(next.error ?? "空间扫描失败")
                    await releaseSession()
                    return
                case .cancelled:
                    setScanning(false)
                    phase = .intro
                    await releaseSession()
                    return
                case .scanning, .unknown:
                    try? await Task.sleep(for: Self.pollInterval)
                    guard isCurrent(generation) else { return }
                }
            } catch {
                guard isCurrent(generation) else { return }
                fail(error)
                await releaseSession()
                return
            }
        }
    }

    /// 扫描完成后按 `initialMode` 落到目录树、切片视角或查重。
    private func enterBrowsing(initialMode: Mode, sessionID: String) async {
        if initialMode == .directory {
            if let rootID = snapshot?.rootID {
                await loadChildren(sessionID: sessionID, nodeID: rootID)
            }
            await loadInsightAndSnapshots(sessionID: sessionID)
            return
        }
        mode = initialMode
        selectedEntryID = nil
        if initialMode == .duplicates {
            await ensureDuplicates()
        } else if initialMode.sliceKind != nil {
            await loadSlice()
        }
        await loadInsightAndSnapshots(sessionID: sessionID)
    }

    /// 为右侧检查器轻量拉取指定目录内体积最大的前几项，不影响当前主列表状态。
    package func inspectorTopChildren(for nodeID: UInt32, limit: UInt32 = 4) async -> [SpaceEntry] {
        guard let sessionID else { return [] }
        let page = try? await engine.listSpaceChildren(
            sessionId: sessionID,
            nodeId: nodeID,
            sort: .allocBytesDesc,
            limit: limit
        )
        return page?.entries ?? []
    }

    package func loadChildren(sessionID: String, nodeID: UInt32) async {
        requestGeneration += 1
        let generation = requestGeneration
        let scanGeneration = self.scanGeneration
        isQuerying = true
        defer {
            if generation == requestGeneration { isQuerying = false }
        }
        do {
            let page = try await engine.listSpaceChildren(
                sessionId: sessionID,
                nodeId: nodeID,
                sort: sort,
                limit: Self.pageLimit
            )
            guard generation == requestGeneration,
                scanGeneration == self.scanGeneration,
                sessionID == self.sessionID
            else { return }
            lastDirectoryID = nodeID
            entries = page.entries
            breadcrumbs = page.breadcrumbs
            totalAllocBytes = page.totalAllocBytes
            totalCount = page.totalCount
            selectedEntryID = page.entries.first?.id
            errorMessage = nil
            ai.onViewChanged()
        } catch {
            guard generation == requestGeneration,
                scanGeneration == self.scanGeneration,
                sessionID == self.sessionID
            else { return }
            errorMessage = error.localizedDescription
        }
    }

    private func loadSlice() async {
        guard let kind = mode.sliceKind, let sessionID else { return }
        requestGeneration += 1
        let generation = requestGeneration
        let scanGeneration = self.scanGeneration
        isQuerying = true
        defer {
            if generation == requestGeneration { isQuerying = false }
        }
        let query = SpaceSliceQuery(
            kind: kind,
            minAllocBytes: mode == .largeFiles ? largeFileThreshold : nil,
            olderThanDays: mode == .staleFiles ? staleDays : nil,
            sort: sort,
            limit: Self.pageLimit
        )
        do {
            let page = try await engine.querySpaceSlice(sessionId: sessionID, query: query)
            guard generation == requestGeneration,
                scanGeneration == self.scanGeneration,
                sessionID == self.sessionID
            else { return }
            entries = page.entries
            breadcrumbs = []
            totalAllocBytes = page.totalAllocBytes
            totalCount = page.totalCount
            selectedEntryID = page.entries.first?.id
            errorMessage = nil
            ai.onViewChanged()
        } catch {
            guard generation == requestGeneration,
                scanGeneration == self.scanGeneration,
                sessionID == self.sessionID
            else { return }
            errorMessage = error.localizedDescription
        }
    }

    private func resetForScan() {
        phase = .scanning
        snapshot = nil
        progress = nil
        entries = []
        breadcrumbs = []
        totalAllocBytes = 0
        totalCount = 0
        selectedEntryID = nil
        lastDirectoryID = nil
        isQuerying = false
        errorMessage = nil
        mode = .directory
        resetDuplicateState()
        resetInsightState()
        resetStaging()
        ai.clearSessionCache()
    }

    private func apply(_ next: SpaceScanSnapshot) {
        snapshot = next
        progress = next.progress
    }

    private func setScanning(_ scanning: Bool) {
        guard isScanning != scanning else { return }
        isScanning = scanning
        onScanningChanged?(scanning)
    }

    private func fail(_ error: any Error) {
        fail(error.localizedDescription)
    }

    private func fail(_ message: String) {
        setScanning(false)
        phase = .failed(message)
        errorMessage = message
    }
}
