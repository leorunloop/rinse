import AppKit
import Foundation
import SwiftUI

/// 界面状态：扫描同一时刻只有一个在跑；系统读数由后台串行队列按 1 Hz 采样驱动。
@MainActor
final class AppModel: ObservableObject {
    enum Phase: Equatable {
        case idle
        case scanning
        case done
        case failed(String)
    }

    /// 采样节奏。Rust 侧按这个节奏识别「隔了太久」的样本（见 `rinse.h` 的 `rinse_sample_json`）。
    private static let sampleInterval: TimeInterval = 1
    /// CPU 读数取最近几次采样的平均。
    ///
    /// 单个 1 秒窗口的读数本身就会跳动，逐秒显示会让人觉得「不准」；活动监视器默认 5 秒
    /// 才更新一次。平均不改变口径，只是不让数字一秒一跳。
    private static let cpuAverageSampleCount = 3

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var status: StatusReport?
    /// 展示用的 CPU 读数（最近几次采样的平均）；没有可用样本时为 `nil`，界面显示「—」而不是 0%。
    @Published private(set) var cpu: CpuStat?
    @Published private(set) var statusError: String?
    @Published private(set) var plan: ScanPlan?
    @Published var panel: RinsePanel = .auto

    /// 所有采样都走这一条串行队列：C ABI 不在主线程执行；而且 Rust 侧的采样器按调用顺序
    /// 配对前后两次读数，并发调用会让窗口互相错位，「重新读取」与定时器必须排队。
    private let sampleQueue = DispatchQueue(label: "io.rinse.sample", qos: .utility)
    private var ticker: DispatchSourceTimer?
    private let isABICompatible: Bool

    /// 窗口完全不可见或系统睡眠时停表；窗口只是失焦不算。
    private var isWindowVisible = true
    private var isSystemSleeping = false
    /// 暂停后恢复的第一帧，窗口长度不可控（刚唤醒、刚可见），它的 CPU 读数不参与平均。
    private var shouldDiscardNextCPUSample = false
    /// 最近几次 CPU 采样，最多 ``cpuAverageSampleCount`` 个。
    private var recentCPUSamples: [CpuStat] = []

    init() {
        isABICompatible = RinseBridge.linkedABIVersion == RinseBridge.supportedABIVersion
        if !isABICompatible {
            // 链接到别的库时先把话说清楚，否则界面只会显示一串读取失败。
            statusError =
                "链接的 Rust 库 ABI 版本是 \(RinseBridge.linkedABIVersion)，"
                + "本 App 需要 \(RinseBridge.supportedABIVersion)，请重新构建"
        }
    }

    var isScanning: Bool { phase == .scanning }

    /// 当前 CPU 平均值覆盖了几次采样；0 表示还没有样本。
    var cpuSampleCount: Int { recentCPUSamples.count }

    /// 当前 CPU 平均值覆盖的大致秒数（每次采样约一个 ``sampleInterval``）。
    var cpuAveragedSeconds: Int { Int(Double(cpuSampleCount) * Self.sampleInterval) }

    // MARK: 系统读数（1 Hz）

    /// 界面出现时调用一次：立刻读一帧（这一帧的 CPU 为空），之后每秒一帧。
    func startLiveUpdates() {
        guard isABICompatible else { return }
        // 启动时就被隐藏（例如 `open -j`）则先不跑，等可见性通知。
        let hasVisibleWindow = NSApp.windows.contains {
            $0.isVisible && $0.occlusionState.contains(.visible)
        }
        isWindowVisible = NSApp.windows.isEmpty || hasVisibleWindow
        guard isWindowVisible else { return }
        startTicker()
        sampleNow()
    }

    /// 立刻补读一帧。与定时器共用队列，不会并发进入 C ABI。
    func refreshStatus() {
        guard isABICompatible else { return }
        sampleNow()
    }

    /// 窗口可见性变化：只有「完全不可见」才停表，失焦或被部分遮挡都继续刷新。
    func setWindowVisible(_ isVisible: Bool) {
        guard isABICompatible, isVisible != isWindowVisible else { return }
        isWindowVisible = isVisible
        if isVisible {
            resumeAfterPause()
        } else {
            pause()
        }
    }

    /// 系统即将睡眠：停表。
    func suspendLiveUpdates() {
        guard isABICompatible else { return }
        isSystemSleeping = true
        pause()
    }

    /// 系统唤醒：恢复采样。
    func resumeLiveUpdates() {
        guard isABICompatible, isSystemSleeping else { return }
        isSystemSleeping = false
        resumeAfterPause()
    }

    private var isPaused: Bool { isSystemSleeping || !isWindowVisible }

    private func pause() {
        ticker?.cancel()
        ticker = nil
        clearCPUAverage()
    }

    private func resumeAfterPause() {
        guard !isPaused else { return }
        shouldDiscardNextCPUSample = true
        startTicker()
        sampleNow()
    }

    private func startTicker() {
        guard ticker == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: sampleQueue)
        timer.schedule(
            deadline: .now() + Self.sampleInterval,
            repeating: Self.sampleInterval,
            leeway: .milliseconds(100)
        )
        timer.setEventHandler { [weak self] in
            let outcome = Result { try RinseBridge.sample() }
            Task { @MainActor in self?.apply(outcome) }
        }
        timer.resume()
        ticker = timer
    }

    private func sampleNow() {
        sampleQueue.async { [weak self] in
            let outcome = Result { try RinseBridge.sample() }
            Task { @MainActor in self?.apply(outcome) }
        }
    }

    private func apply(_ outcome: Result<StatusReport, Error>) {
        let report: StatusReport
        switch outcome {
        case .success(let value):
            report = value
        case .failure(let error):
            statusError = "读取系统状态失败：\(error.localizedDescription)"
            return
        }
        status = report
        statusError = nil

        if shouldDiscardNextCPUSample {
            shouldDiscardNextCPUSample = false
            clearCPUAverage()
        } else if let sample = report.cpu {
            recentCPUSamples.append(sample)
            recentCPUSamples = Array(recentCPUSamples.suffix(Self.cpuAverageSampleCount))
            cpu = Self.average(of: recentCPUSamples)
        } else {
            // Rust 侧判定这次没有可用的 CPU 读数：清空平均，界面显示「—」而不是旧数字。
            clearCPUAverage()
        }
    }

    private func clearCPUAverage() {
        recentCPUSamples.removeAll()
        cpu = nil
    }

    /// 各分量取平均；`windowMs` 取总和，`cores` 取最新一帧的。
    private static func average(of samples: [CpuStat]) -> CpuStat? {
        guard let latest = samples.last else { return nil }
        let count = Double(samples.count)
        func mean(_ component: KeyPath<CpuStat, Double>) -> Double {
            samples.reduce(0) { $0 + $1[keyPath: component] } / count
        }
        return CpuStat(
            userPercent: mean(\.userPercent),
            systemPercent: mean(\.systemPercent),
            idlePercent: mean(\.idlePercent),
            nicePercent: mean(\.nicePercent),
            windowMs: samples.reduce(0) { $0 + $1.windowMs },
            cores: latest.cores
        )
    }

    // MARK: 扫描

    /// 按当前选中的面板开始一次扫描；已经在扫描时什么都不做。
    func scan() {
        guard !isScanning else { return }
        phase = .scanning
        let request = ScanRequest(
            home: status?.home ?? NSHomeDirectory(),
            panel: panel,
            walker: "fast",
            maxSeconds: nil
        )

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let outcome = Result { try RinseBridge.scan(request) }
            Task { @MainActor in self?.finishScan(outcome) }
        }
    }

    private func finishScan(_ outcome: Result<ScanPlan, Error>) {
        switch outcome {
        case .success(let plan):
            self.plan = plan
            phase = .done
        case .failure(let error):
            phase = .failed(error.localizedDescription)
        }
    }

    /// 入选项的 id 集合，供结果表标记。
    var selectedFindingIDs: Set<String> { Set(plan?.selected.map(\.findingId) ?? []) }
}
