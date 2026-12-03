import Foundation
import Observation
import RinseContract

/// 主窗口顶层页面路由。
package enum AppRoute: Equatable, Sendable {
    case overview
    case scan
}

/// 界面状态：系统读数（每秒一帧），以及扫描（同一时刻只有一个在跑）。
///
/// 这里不碰 AppKit，也不知道内核是怎么调用的：窗口与系统事件由视图转进来，内核经由
/// ``RinseEngine`` 注入，所以全部状态变化都能在测试里用假内核驱动。
@MainActor
@Observable
package final class AppModel {
    /// 扫描进行到哪一步。
    package enum ScanPhase: Equatable, Sendable {
        /// 还没扫描过。
        case idle
        case scanning
        /// 最近一次扫描成功，结果在 ``AppModel/lastScan``。
        case done
        /// 最近一次扫描失败，附给人看的原因。
        case failed(String)
    }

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
    package private(set) var route: AppRoute = .overview
    package private(set) var scanPhase: ScanPhase = .idle
    /// 当前进行中扫描的开始时间；未在扫描时为 `nil`。
    package private(set) var scanStartedAt: Date?
    /// 最近一次成功的扫描。重新扫描期间、以及重新扫描失败之后，都保留上一次的结果。
    package private(set) var lastScan: CompletedScan?
    /// 下一次扫描用的档位。
    package var panel: PanelChoice = .auto

    private let engine: any RinseEngine
    /// 内核接口对不上时的说明；对得上为 `nil`。对不上就不再调用内核的任何入口。
    private let engineIncompatibility: String?

    /// 内核接口不兼容时的错误说明；兼容时为 `nil`。
    package var engineIncompatibilityMessage: String? {
        engineIncompatibility
    }

    private var hasAppeared = false
    /// 窗口完全不可见时停止刷新；只是失焦或被部分遮挡不算。
    private var isWindowVisible = true
    private var isSystemSleeping = false

    /// 停止刷新后恢复的第一帧，窗口长度不可控（刚唤醒、刚可见），它的 CPU 读数不参与平均。
    @ObservationIgnored private var shouldDiscardNextCPUSample = false
    @ObservationIgnored private var recentCPUSamples = CPUSampleWindow()

    package init(engine: any RinseEngine) {
        self.engine = engine
        do {
            try engine.checkCompatibility()
            engineIncompatibility = nil
        } catch {
            engineIncompatibility = error.localizedDescription
        }
        // 接口对不上时先把话说清楚，否则界面只会一直停在「读取中」。
        statusError = engineIncompatibility
    }

    // MARK: 系统读数

    /// 现在该不该每秒刷新读数：内核可用、界面已经出现、窗口看得见、系统没在睡眠。
    package var isLive: Bool {
        engineIncompatibility == nil && hasAppeared && isWindowVisible && !isSystemSleeping
    }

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

    /// 返回概览首页；若正在扫描，任务继续在后台完成。
    package func openOverview() {
        route = .overview
    }

    /// 切到独立扫描页展示最近一次扫描结果（或当前状态）。
    package func openScanResults() {
        route = .scan
    }

    /// 切到独立扫描页；若未在扫描且内核兼容则触发扫描，若已在扫描中则仅切回扫描页。
    package func startOrOpenScan() async {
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
        let panel = panel
        do {
            let home = try await scanRoot()
            let plan = try await engine.scan(ScanRequest(home: home, panel: panel))
            lastScan = CompletedScan(home: home, plan: plan)
            scanStartedAt = nil
            scanPhase = .done
        } catch {
            scanStartedAt = nil
            scanPhase = .failed(error.localizedDescription)
        }
    }

    /// 扫描根取内核报告的 home（它认 `RINSE_HOME`），不另外去问系统；还没读到过就现读一次。
    private func scanRoot() async throws -> String {
        if let home = status?.home {
            return home
        }
        return try await engine.status().home
    }
}
