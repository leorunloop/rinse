import Foundation
import SwiftUI

/// 界面状态机：扫描只有一个在跑，结果与错误都落在同一个地方。
@MainActor
final class AppModel: ObservableObject {
    enum Phase: Equatable {
        case idle
        case scanning
        case done
        case failed(String)
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var status: StatusReport?
    @Published private(set) var statusError: String?
    @Published private(set) var plan: ScanPlan?
    @Published var panel: RinsePanel = .auto

    private let formatter = DateComponentsFormatter()

    var isScanning: Bool { phase == .scanning }

    // MARK: 状态

    func refreshStatus() {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let json = RinseBridge.statusJSON()
            guard let self else { return }
            if let json, let report = try? RinseDecode.status(json) {
                Task { @MainActor in self.apply(status: report) }
            } else {
                Task { @MainActor in self.statusError = "读取系统状态失败（详见 stderr）" }
            }
        }
    }

    private func apply(status report: StatusReport) {
        status = report
        statusError = nil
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