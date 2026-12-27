import Foundation
import Observation
import RinseContract

/// 界面状态：系统读数（每秒一帧），以及扫描（同一时刻只有一个在跑）。
///
/// 这里不碰 AppKit，也不知道内核是怎么调用的：窗口与系统事件由视图转进来，内核经由
/// ``RinseEngine`` 注入，所以全部状态变化都能在测试里用假内核驱动。
@MainActor
@Observable
package final class AppModel {

    /// 采样节奏。内核按这个节奏识别「隔了太久」的样本（见 `rinse.h` 的 `rinse_sample_json`）。
    private static let sampleInterval: Duration = .seconds(1)
    /// 定时允许的偏差：读数不需要卡准整秒，留出余量让系统合并唤醒。
    private static let sampleTolerance: Duration = .milliseconds(100)

    /// 最近一次读到的系统状态；一次都没读到时为 `nil`。CPU 不从这里取，见 ``cpu``。
    package private(set) var status: StatusReport?
    /// 最近一次读到的磁盘状态，仅在数值变化时触发依赖视图更新。
    package private(set) var disk: DiskStat?
    /// 最近一次读到的内存状态，仅在数值变化时触发依赖视图更新。
    package private(set) var memory: MemoryStat?
    /// 最近一次读到的完全磁盘访问状态，仅在变化时触发依赖视图更新。
    package private(set) var fullDiskAccess: FullDiskAccess?
    /// 最近一次系统状态读数的生成时间戳（Unix 秒）。
    package private(set) var statusTimestampUnix: UInt64?
    /// 最近一次读取失败的原因；读取成功后清空。内核接口对不上时是那条说明，并且不会再变。
    package private(set) var statusError: String?
    /// 展示用的 CPU 读数；没有可用样本时为 `nil`，界面显示「—」而不是 0%。
    package private(set) var cpu: CPUAverage?
    /// 供趋势图单独订阅的 60 秒 CPU 历史切片。
    package let cpuTrend = CPUTrendModel()
    /// 最近一次读到的主机硬件与负载摘要。
    package private(set) var systemInfo: SystemInfo?
    /// 最近一次读到的每核实时 CPU 占用（0–100）。
    package private(set) var cpuCoresPercent: [Double] = []
    /// 最近一次读到的网络实时吞吐与累计流量。
    package private(set) var network: NetworkStat?
    /// 供网络曲线图单独订阅的 60 秒吞吐历史。
    package let networkTrend = NetworkTrendModel()
    /// 最近一次读到的磁盘底层 I/O 吞吐与累计字节。
    package private(set) var diskIo: DiskIoStat?
    /// 最近一次读到的电源与电池状态。
    package private(set) var power: PowerStat?
    /// 当前系统热状态（来自 `ProcessInfo`）。
    package private(set) var thermalState: ProcessInfo.ThermalState = ProcessInfo.processInfo.thermalState
    /// 当前 CPU 占用最高的进程榜单。
    package private(set) var topCpuProcesses: [ProcessEntry] = []
    /// 当前常驻内存最高的进程榜单。
    package private(set) var topMemoryProcesses: [ProcessEntry] = []
    /// 是否正在概览页内展示「释放内存」整页子视图。
    package private(set) var isShowingMemoryDrain = false

    /// 供跨文件外壳扩展切换内存子页，同时保持字段的私有 setter。
    func setMemoryDrainPresentation(_ showing: Bool) {
        if showing {
            route = .overview
        }
        isShowingMemoryDrain = showing
    }

    /// 空间扫描是否在后台进行，供四段导航显示呼吸点。
    package private(set) var isSpaceScanning = false
    package private(set) var route: AppRoute = .overview
    package private(set) var scanPhase: ScanPhase = .idle
    /// 当前进行中扫描的开始时间；未在扫描时为 `nil`。
    package private(set) var scanStartedAt: Date?
    /// 最近一次成功的扫描。重新扫描期间、以及重新扫描失败之后，都保留上一次的结果。
    package private(set) var lastScan: CompletedScan?
    /// 正在就地按需补扫的单个扫描域；未在补扫时为 `nil`。
    package private(set) var supplementingDomain: ScanDomain?
    /// 最近一次按需补扫失败的原因；成功或重新扫描时清空。
    package private(set) var supplementScanError: String?
    /// 下一次扫描用的档位。
    package var panel: PanelChoice = .auto
    /// 一键清理的状态。
    package private(set) var cleanPhase: CleanPhase = .idle
    /// 已成功移入废纸篓的发现 id：对应行置灰并禁止二次清理。重新扫描时清空。
    package private(set) var cleanedFindingIDs: Set<String> = []
    /// 最近一次**成功**的清理报告。
    ///
    /// 单独存一份而不是只放在 `cleanPhase` 里：下一次清理会先进入 `.applying`，
    /// 若那一批失败，`cleanPhase` 变成 `.failed`，上一批的撤销入口就再也回不来了——
    /// 而那些文件确实还在废纸篓里。所以撤销能力必须独立于当前阶段存活。
    package private(set) var lastBatch: ApplyReport?
    /// 最近一次清理后的离线复核建议；没有清理结果时为 `nil`。
    package private(set) var lastReview: ApplyReviewAdvice?
    /// 最近一次加载的用户配置；配置窗保存后也会回写这里。
    package var config = RinseConfig.default
    /// 最近一次配置写入失败的原因。
    package var configError: String?

    /// 供同模块的状态扩展复用同一个内核入口。
    package let engine: any RinseEngine
    /// 卸载页状态机；只通过独立协议消费系统动作，不直接触碰 AppKit。
    package let uninstall: UninstallModel
    /// 内存释放子页状态机；与 1 Hz 采样完全隔离。
    package let memoryDrain: MemoryDrainModel
    /// 空间透视只读页状态机；与 1 Hz 采样完全隔离。
    package let space: SpaceViewModel
    /// 智能顾问页状态机；管理模型接入配置与诊断提案。
    package let advisor: AdvisorViewModel
    /// 定时只读扫描代理；真实 App 注入 LaunchAgent 实现，单测用假实现。
    package let scheduleAgent: any ScheduleAgentManaging
    /// 菜单栏图标、驻留与首次 FDA 引导偏好。
    package let shellPreferences: ShellPreferences
    /// FDA 引导的轻量展示状态与系统跳转器。
    package let shellState: AppShellState
    /// 待处理摘要与调度状态的可观察容器。
    package let pendingPlanState: PendingPlanState
    /// 应用内更新状态机；菜单栏与设置窗共用。
    package let updater: AppUpdateModel
    /// 内核接口对不上时的说明；对得上为 `nil`。对不上就不再调用内核的任何入口。
    private let engineIncompatibility: String?

    /// 内核接口不兼容时的错误说明；兼容时为 `nil`。
    package var engineIncompatibilityMessage: String? { engineIncompatibility }

    private var hasAppeared = false
    /// 窗口完全不可见时停止刷新；只是失焦或被部分遮挡不算。
    private var isWindowVisible = true
    private var isSystemSleeping = false

    /// 停止刷新后恢复的第一帧，窗口长度不可控（刚唤醒、刚可见），它的 CPU 读数不参与平均。
    @ObservationIgnored private var shouldDiscardNextCPUSample = false
    @ObservationIgnored private var recentCPUSamples = CPUSampleWindow()

    package init(
        engine: any RinseEngine,
        uninstallSystem: any UninstallSystemService = NoopUninstallSystemService(),
        memoryDrainSystem: any MemoryDrainSystemService = NoopMemoryDrainSystemService(),
        scheduleAgent: any ScheduleAgentManaging = NoopScheduleAgentManager(),
        shellPreferences: ShellPreferences = ShellPreferences(),
        fdaGuideSystem: any FDAGuideSystemOpening = SystemFDAGuideOpener(),
        updater: AppUpdateModel? = nil,
        advisor: AdvisorViewModel? = nil
    ) {
        self.engine = engine
        self.scheduleAgent = scheduleAgent
        self.shellPreferences = shellPreferences
        shellState = AppShellState(system: fdaGuideSystem)
        pendingPlanState = PendingPlanState()
        self.updater = updater ?? AppUpdateModel()
        self.advisor = advisor ?? AdvisorViewModel()
        uninstall = UninstallModel(
            engine: engine,
            system: uninstallSystem,
            home: { [engine] in try await engine.status().home }
        )
        memoryDrain = MemoryDrainModel(engine: engine, system: memoryDrainSystem)
        space = SpaceViewModel(engine: engine)
        do {
            try engine.checkCompatibility()
            engineIncompatibility = nil
        } catch {
            engineIncompatibility = error.localizedDescription
        }
        // 接口对不上时先把话说清楚，否则界面只会一直停在「读取中」。
        statusError = engineIncompatibility
        uninstall.onCompleted = { [weak self] in
            guard let self else { return }
            await self.refreshStatus()
            await self.uninstall.reloadInstalledApps()
        }
        memoryDrain.onCompleted = { [weak self] in
            await self?.refreshStatus()
        }
        space.onScanningChanged = { [weak self] scanning in
            self?.isSpaceScanning = scanning
        }
        space.onMutated = { [weak self] in
            CompletionChime.playIfEnabled()
            await self?.refreshStatus()
        }
        space.onGuide = { [weak self] target in
            guard let self else { return }
            switch target {
            case .clean:
                self.openScanResults()
            case .uninstall:
                self.openUninstall()
            case .unknown:
                break
            }
        }
    }

    // MARK: 系统读数

    /// 现在该不该每秒刷新读数：内核可用、界面已经出现、窗口看得见、系统没在睡眠。
    package var isLive: Bool { engineIncompatibility == nil && hasAppeared && isWindowVisible && !isSystemSleeping }

    /// 界面出现时调用一次。启动时窗口就被隐藏（例如 `open -j`）则先不刷新，等它可见。
    package func startLiveUpdates(isWindowVisible: Bool) {
        updateLiveness {
            hasAppeared = true
            self.isWindowVisible = isWindowVisible
        }
    }

    /// 窗口可见性变化。
    package func setWindowVisible(_ isVisible: Bool) {
        updateLiveness { isWindowVisible = isVisible }
    }

    /// 系统即将睡眠。
    package func systemWillSleep() {
        updateLiveness { isSystemSleeping = true }
    }

    /// 系统已唤醒。
    package func systemDidWake() {
        updateLiveness { isSystemSleeping = false }
    }

    /// 每隔一个采样间隔读一帧，直到所在的任务被取消。先读一帧，不等第一个间隔。
    ///
    /// 由视图在 ``isLive`` 为真期间驱动；它自己不判断该不该跑。
    package func runLiveSampling() async {
        while !Task.isCancelled {
            await sampleOnce()
            try? await Task.sleep(for: Self.sampleInterval, tolerance: Self.sampleTolerance)
        }
    }

    /// 读一帧带 CPU 的系统状态。失败时保留上一帧读数，只记下原因。
    package func sampleOnce() async {
        guard engineIncompatibility == nil else { return }
        do {
            let report = try await engine.sample()
            // 等结果的这段时间里刷新被叫停了（窗口隐藏、系统睡眠）：这一帧不再算数。
            guard !Task.isCancelled else { return }
            show(report)
            record(cpu: report.cpu)
            networkTrend.append(report.network)
        } catch {
            statusError = Self.readFailure(error)
        }
    }

    /// 立刻补读一次磁盘、内存与完全磁盘访问。
    ///
    /// 不动 CPU：它由前后两帧求差，按自己的节奏走；中途插进一帧只会得到一个窗口太短的读数。
    package func refreshStatus() async {
        guard engineIncompatibility == nil else { return }
        do {
            show(try await engine.status())
        } catch {
            statusError = Self.readFailure(error)
        }
    }

    private static func readFailure(_ error: any Error) -> String {
        "读取系统状态失败：\(error.localizedDescription)"
    }

    /// 改动与「该不该刷新」有关的状态，并处理由此带来的开与停。
    private func updateLiveness(_ change: () -> Void) {
        let wasLive = isLive
        change()
        guard isLive != wasLive else { return }
        if isLive {
            shouldDiscardNextCPUSample = true
        } else {
            clearCPUAverage()
        }
    }

    private func show(_ report: StatusReport) {
        status = report
        if disk != report.disk {
            disk = report.disk
        }
        if memory != report.memory {
            memory = report.memory
        }
        if fullDiskAccess != report.fullDiskAccess {
            fullDiskAccess = report.fullDiskAccess
        }
        if statusTimestampUnix != report.generatedAtUnix {
            statusTimestampUnix = report.generatedAtUnix
        }
        if systemInfo != report.system {
            systemInfo = report.system
        }
        let nextCores = report.cpuCoresPercent ?? []
        if cpuCoresPercent != nextCores {
            cpuCoresPercent = nextCores
        }
        if network != report.network {
            network = report.network
        }
        if diskIo != report.diskIo {
            diskIo = report.diskIo
        }
        if power != report.power {
            power = report.power
        }
        let nextThermal = ProcessInfo.processInfo.thermalState
        if thermalState != nextThermal {
            thermalState = nextThermal
        }
        let nextTopCpu = report.topCpuProcesses ?? []
        if topCpuProcesses != nextTopCpu {
            topCpuProcesses = nextTopCpu
        }
        let nextTopMem = report.topMemoryProcesses ?? []
        if topMemoryProcesses != nextTopMem {
            topMemoryProcesses = nextTopMem
        }
        statusError = nil
    }

    private func record(cpu sample: CPUStat?) {
        if shouldDiscardNextCPUSample {
            shouldDiscardNextCPUSample = false
            clearCPUAverage()
        } else if let sample {
            recentCPUSamples.append(sample)
            cpu = recentCPUSamples.average
            cpuTrend.append(sample)
        } else {
            // 内核判定这一帧没有可用的 CPU 读数：清空平均，界面显示「—」而不是旧数字。
            clearCPUAverage()
        }
    }

    private func clearCPUAverage() {
        recentCPUSamples.removeAll()
        cpu = nil
        cpuTrend.removeAll()
        networkTrend.removeAll()
        cpuCoresPercent = []
        topCpuProcesses = []
    }

    // MARK: 路由与扫描

    /// 供跨文件路由扩展统一切换主路由，同时收起概览内的内存子页。
    func switchRoute(_ next: AppRoute) {
        isShowingMemoryDrain = false
        route = next
    }

    /// 切到独立扫描页；若未在扫描且内核兼容则触发扫描，若已在扫描中则仅切回扫描页。
    package func startOrOpenScan() async {
        isShowingMemoryDrain = false
        if scanPhase == .scanning {
            route = .scan
            return
        }
        guard engineIncompatibility == nil else { return }
        route = .scan
        await scan()
    }

    /// 按当前选中的档位扫描一次，结束后才返回；已经在扫描时什么都不做。
    package func scan() async {
        guard scanPhase != .scanning else { return }
        if let engineIncompatibility {
            scanPhase = .failed(engineIncompatibility)
            return
        }
        scanPhase = .scanning
        scanStartedAt = Date()
        supplementingDomain = nil
        supplementScanError = nil
        // 默认「自动」档直接按标准档全量覆盖五大扫描域（应用缓存 / 包缓存 / 系统日志 / 开发产物 / 恢复状态），
        // 同时保持只将安全项纳入默认「建议清理」，避免谨慎项被误勾；用户在设置里显式选了其他档位则按用户设置走。
        let effectivePanel: PanelChoice = (panel == .auto) ? .standard : panel
        do {
            let home = try await scanRoot()
            let plan = try await engine.scan(ScanRequest(home: home, panel: effectivePanel))
            lastScan = CompletedScan(home: home, plan: plan)
            // 新一次扫描意味着列表重排：上一次的「已移入废纸篓」标记不再适用。
            cleanedFindingIDs = []
            cleanPhase = .idle
            scanStartedAt = nil
            scanPhase = .done
        } catch {
            scanStartedAt = nil
            scanPhase = .failed(error.localizedDescription)
        }
    }

    /// 对单个未检查域发起就地按需补扫，并将该域发现无损合并到当前 `lastScan`。
    package func scanDomain(_ domain: ScanDomain) async {
        guard scanPhase != .scanning, supplementingDomain == nil, let current = lastScan else { return }
        if let engineIncompatibility {
            supplementScanError = engineIncompatibility
            return
        }
        supplementingDomain = domain
        supplementScanError = nil
        do {
            let request = ScanRequest(
                home: current.home,
                panel: domain.supplementPanelChoice,
                targetIDs: domain.targetIDs
            )
            let supplementPlan = try await engine.scan(request)
            if let latest = lastScan, latest.plan.generatedAtUnix == current.plan.generatedAtUnix {
                lastScan = latest.merging(domain: domain, supplementPlan: supplementPlan)
            }
            supplementingDomain = nil
        } catch {
            supplementScanError = error.localizedDescription
            supplementingDomain = nil
        }
    }

    /// 执行一次清理。
    ///
    /// 无论如何都会重新读一次系统状态：清理改变了磁盘占用，界面上的读数必须跟上。
    package func applyClean(scopeLabel: String, items: [ApplyItem]) async {
        guard !isCleaning, !items.isEmpty else { return }
        if let engineIncompatibility {
            cleanPhase = .failed(engineIncompatibility)
            return
        }
        cleanPhase = .applying
        do {
            let home = try await scanRoot()
            let request = ApplyRequest(
                home: home,
                scopeLabel: scopeLabel,
                // 只有用户真正勾了谨慎项，才向内核授权。
                allowCaution: items.contains { $0.risk == .caution },
                items: items
            )
            let report = try await engine.apply(request)
            lastReview = try? await engine.reviewClean(scopeLabel: scopeLabel, report: report)
            // 清理完成提示音：与扫描完成沿用同一个开关与同一段声音。
            CompletionChime.playIfEnabled()
            cleanedFindingIDs.formUnion(report.trashedOutcomes.map(\.findingID))
            if report.canRollback {
                lastBatch = report
            }
            cleanPhase = .applied(report)
            await refreshStatus()
        } catch {
            cleanPhase = .failed(error.localizedDescription)
            await refreshStatus()
        }
    }

    /// 撤销最近一次**成功**的清理。
    ///
    /// 依据 `lastBatch` 而不是当前阶段：上一批成功后用户又清了一批并失败时，
    /// 上一批仍然可撤销。
    package func rollbackLastClean() async {
        guard let report = lastBatch, report.canRollback, !isCleaning else { return }
        cleanPhase = .rollingBack(batchID: report.batchID)
        do {
            let home = try await scanRoot()
            let result = try await engine.rollback(RollbackRequest(home: home, batchID: report.batchID))
            // 成功放回的条目恢复正常行态；跳过的（原路径已被重建）保持已清理标记。
            cleanedFindingIDs.subtract(result.restoredIDs)
            // 撤销过的批次不再可撤销：重复点会把已放回的文件再"移回"，没有意义。
            lastBatch = nil
            cleanPhase = .rolledBack(result)
            await refreshStatus()
        } catch {
            cleanPhase = .failed(error.localizedDescription)
        }
    }

    /// 收起清理结果条，回到普通浏览态（不影响 ``cleanedFindingIDs``）。
    package func dismissCleanResult() {
        guard !isCleaning else { return }
        lastReview = nil
        cleanPhase = .idle
    }
}
