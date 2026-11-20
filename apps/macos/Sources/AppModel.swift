import AppKit
import Foundation
import SwiftUI

/// 界面状态机：扫描只有一个在跑；系统读数由后台串行队列按 1 Hz 采样驱动。
@MainActor
final class AppModel: ObservableObject {
    enum Phase: Equatable {
        case idle
        case scanning
        case done
        case failed(String)
    }

    /// 1 Hz：Rust 侧的 CPU 采样窗口也按 1 秒算（`rinse.h` 的 `rinse_sample_json`）。
    private static let sampleInterval: TimeInterval = 1
    /// 显示层平滑窗口：1 秒窗口的 CPU 抖动可达 ±15 个点，面板取最近 3 次（≈3 秒）平均，
    /// 与活动监视器（默认 5 秒更新）的观感对齐。口径不变，只是别让数字一秒跳一次。
    private static let cpuAverageWindow = 3

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var status: StatusReport?
    /// 展示用的 CPU 读数：首次采样与「暂停后恢复的首帧」为 `nil`，界面显示「—」而不是 0%。
    @Published private(set) var cpu: CpuStat?
    @Published private(set) var statusError: String?
    @Published private(set) var plan: ScanPlan?
    @Published var panel: RinsePanel = .auto

    /// 所有采样都走这一条串行队列：C ABI 不在主线程执行；而且 Rust 的采样器按调用顺序
    /// 配对 tick，并发调用会互相偷窗口，「重新读取」与 1 Hz 定时器必须排队。
    private let sampleQueue = DispatchQueue(label: "io.rinse.sample", qos: .utility)
    private var ticker: DispatchSourceTimer?
    private let abiMatches: Bool

    /// 窗口完全不可见（occlusion）或系统睡眠时停表；窗口失焦不算暂停。
    private var isWindowVisible = true
    private var isSystemSleeping = false
    /// 暂停后恢复的第一帧窗口长度不可控（唤醒/刚可见），它的 CPU 不可信，整帧丢弃。
    private var discardNextCPU = false
    /// 最近几次 CPU 采样，最多 [`cpuAverageWindow`] 个；空窗时界面显示「—」。
    private var cpuSamples: [CpuStat] = []

    init() {
        abiMatches = RinseBridge.abiVersion == RinseBridge.supportedABIVersion
        if !abiMatches {
            // 链接到旧库时先在这里把话说清楚，否则界面只会显示一串读取失败。
            let message = "链接的 Rust 库 ABI 版本是 \(RinseBridge.abiVersion)，"
                + "本 App 需要 \(RinseBridge.supportedABIVersion)，请重新构建"
            statusError = message
            FileHandle.standardError.write(Data("[rinse] \(message)\n".utf8))
        }
    }

    var isScanning: Bool { phase == .scanning }

    /// 当前平均值覆盖的采样次数（0–3），界面用它标注「近 N 秒」；0 表示还没样本。
    var cpuWindowSeconds: Int { cpuSamples.count }

    // MARK: 系统读数（1 Hz）

    /// 界面出现时调用一次：立刻补一帧（CPU 首帧为 null），之后每 1 秒一帧。
    func startLiveUpdates() {
        guard abiMatches else { return }
        // 启动就被隐藏（例如 `open -j`）时先别跑，等可见性通知。
        let visibleWindows = NSApp.windows.filter {
            $0.isVisible && $0.occlusionState.contains(.visible)
        }
        isWindowVisible = NSApp.windows.isEmpty || !visibleWindows.isEmpty
        guard isWindowVisible else { return }
        startTicker()
        sampleNow()
    }

    /// 「重新读取」按钮：立刻补一帧。与 1 Hz 定时器共用队列，不会并发进 C ABI。
    func refreshStatus() {
        guard abiMatches else { return }
        sampleNow()
    }

    /// 窗口可见性变化：只有「完全不可见」才停表，失焦/被部分遮挡都继续刷新。
    func setWindowVisible(_ visible: Bool) {
        guard abiMatches, visible != isWindowVisible else { return }
        isWindowVisible = visible
        if visible {
            resumeAfterPause()
        } else {
            stopTicker()
            resetCPUWindow()
        }
    }

    /// 系统即将睡眠：停表（睡眠期间 tick 不增长，采到的窗口没有意义）。
    func suspendLiveUpdates() {
        guard abiMatches else { return }
        isSystemSleeping = true
        stopTicker()
        resetCPUWindow()
    }

    /// 系统唤醒：恢复 1 Hz，并丢弃首帧 CPU（间隔不可控）。
    func resumeLiveUpdates() {
        guard abiMatches, isSystemSleeping else { return }
        isSystemSleeping = false
        resumeAfterPause()
    }

    private var isPaused: Bool { isSystemSleeping || !isWindowVisible }

    private func startTicker() {
        guard ticker == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: sampleQueue)
        timer.schedule(
            deadline: .now() + Self.sampleInterval,
            repeating: Self.sampleInterval,
            leeway: .milliseconds(100)
        )
        timer.setEventHandler { [weak self] in
            let report = AppModel.readSample()
            Task { @MainActor in self?.apply(sample: report) }
        }
        timer.resume()
        ticker = timer
    }

    private func stopTicker() {
        ticker?.cancel()
        ticker = nil
    }

    /// 暂停后恢复：置「丢弃首帧」再补一帧，这样界面先显示「—」，下一帧才是 1 秒窗口的读数。
    private func resumeAfterPause() {
        guard !isPaused else { return }
        discardNextCPU = true
        startTicker()
        sampleNow()
    }

    /// 在采样队列上立刻补一帧。
    private func sampleNow() {
        sampleQueue.async {
            let report = AppModel.readSample()
            Task { @MainActor in self.apply(sample: report) }
        }
    }

    /// FFI 调用 + 解码。`nonisolated` 让它可以跑在采样队列上，不碰主线程。
    nonisolated private static func readSample() -> StatusReport? {
        guard let json = RinseBridge.sampleJSON() else { return nil }
        return try? RinseDecode.status(json)
    }

    private func apply(sample report: StatusReport?) {
        guard let report else {
            statusError = "读取系统状态失败（详见 stderr）"
            return
        }
        status = report
        if discardNextCPU {
            // 恢复后的首帧：CPU 窗口长度不可控，不参与平均，界面回到「—」。
            discardNextCPU = false
            resetCPUWindow()
        } else if let sample = report.cpu {
            cpuSamples.append(sample)
            if cpuSamples.count > Self.cpuAverageWindow {
                cpuSamples.removeFirst(cpuSamples.count - Self.cpuAverageWindow)
            }
            cpu = Self.average(cpuSamples)
        } else {
            // Rust 判定这次没有可用 CPU（首帧 / 间隔超过 3 倍窗口）：空窗，显示「—」。
            resetCPUWindow()
        }
        statusError = nil
    }

    /// 清空平滑窗口；界面随即显示「—」而不是旧数字。
    private func resetCPUWindow() {
        cpuSamples.removeAll()
        cpu = nil
    }

    /// 最近几次采样的分量平均；`window_ms` 累加，`cores` 取最新一帧。
    private static func average(_ samples: [CpuStat]) -> CpuStat? {
        guard let last = samples.last else { return nil }
        let count = Double(samples.count)
        let mean = { (value: (CpuStat) -> Double) in
            samples.reduce(0.0) { $0 + value($1) } / count
        }
        return CpuStat(
            userPercent: mean(\.userPercent),
            systemPercent: mean(\.systemPercent),
            idlePercent: mean(\.idlePercent),
            nicePercent: mean(\.nicePercent),
            windowMs: samples.reduce(0) { $0 + $1.windowMs },
            cores: last.cores
        )
    }

    // MARK: 扫描

    func scan() {
        guard !isScanning else { return }
        phase = .scanning
        let home = status?.home ?? NSHomeDirectory()
        let request = ScanRequest(
            home: home,
            panel: panel.rawValue,
            walker: "fast",
            maxSeconds: nil
        )

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            guard let json = RinseBridge.scanJSON(request) else {
                Task { @MainActor in self.fail("扫描失败：FFI 返回空（详见 stderr）") }
                return
            }
            do {
                let decoded = try RinseDecode.plan(json)
                Task { @MainActor in self.finish(decoded) }
            } catch {
                Task { @MainActor in self.fail("解析扫描结果失败：\(error.localizedDescription)") }
            }
        }
    }

    private func finish(_ decoded: ScanPlan) {
        plan = decoded
        phase = .done
    }

    private func fail(_ message: String) {
        phase = .failed(message)
    }

    /// 供界面展示的扫描摘要，例如「fast · 1,051,788 文件 · 7.8 秒」。
    var scanSummary: String? {
        guard let plan else { return nil }
        let seconds = String(format: "%.1f", Double(plan.scan.elapsedMs) / 1000)
        return "\(plan.scan.walker) · \(Format.count(plan.scan.files)) 文件 · \(seconds) 秒"
    }

    /// 选档理由（自动档才有意义，但用户指定时也显示一条）。
    var dispatchReasons: [String] { plan?.dispatch.reasons ?? [] }

    /// 结果是否为下界（有目录读不到 / 时限内没扫完）。
    var isLowerBound: Bool { plan?.isLowerBound ?? false }

    var selectedIDs: Set<String> { Set(plan?.selected.map(\.findingId) ?? []) }
}