import Foundation
import Observation
import RinseContract

/// 设置窗状态：配置只在打开设置时读取，保存后以内核规范化结果为准。
@MainActor
@Observable
package final class SettingsModel {
    /// 当前配置。
    package var config = RinseConfig.default
    /// 正在读取。
    package private(set) var isLoading = false
    /// 正在保存。
    package private(set) var isSaving = false
    /// 最近一次错误；成功保存后清空。
    package private(set) var error: String?
    /// 最近一次后台扫描摘要。
    package var pendingPlan: PendingPlanSnapshot?
    /// 最近一次同步后的调度代理状态。
    package var scheduleAgentState: ScheduleAgentState = .disabled
    /// 是否正在执行手动试跑。
    package private(set) var isRunningOnce = false

    private let engine: any RinseEngine
    private let scheduleAgent: any ScheduleAgentManaging
    private let home: String
    /// 保存成功后广播给主窗口；设置窗独立打开时也用它同步提示音与排除项。
    @ObservationIgnored package var onSaved: (@MainActor (RinseConfig) async -> Void)?
    /// 试跑刷新摘要后同步主窗口概览页。
    @ObservationIgnored package var onPendingPlanChanged: (@MainActor (PendingPlanSnapshot?) async -> Void)?

    package init(
        engine: any RinseEngine,
        home: String = ProcessInfo.processInfo.environment["RINSE_HOME"]
            ?? NSHomeDirectory(),
        scheduleAgent: any ScheduleAgentManaging = NoopScheduleAgentManager(),
        onSaved: (@MainActor (RinseConfig) async -> Void)? = nil,
        onPendingPlanChanged: (@MainActor (PendingPlanSnapshot?) async -> Void)? = nil
    ) {
        self.engine = engine
        self.scheduleAgent = scheduleAgent
        self.home = home
        self.onSaved = onSaved
        self.onPendingPlanChanged = onPendingPlanChanged
    }

    /// 读取配置。
    package func load() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            config = try await engine.loadConfig(home: home)
            normalizeUnknownPanels()
            CompletionChime.isEnabled = config.soundEnabled
            error = nil
            await onSaved?(config)
            await refreshPendingPlan()
            await refreshAgentState()
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// 保存配置。
    package func save() async {
        guard !isSaving else { return }
        isSaving = true
        defer { isSaving = false }
        do {
            config.schedule.intervalHours = min(max(config.schedule.intervalHours, 24), 720)
            normalizeUnknownPanels()
            config = try await engine.saveConfig(home: home, config: config)
            CompletionChime.isEnabled = config.soundEnabled
            error = nil
            scheduleAgentState = await scheduleAgent.sync(schedule: config.schedule)
            await onSaved?(config)
            await refreshPendingPlan()
            await refreshAgentState()
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// 添加一条排除路径；空行忽略。
    package func addExcludedPath(_ path: String) {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !config.excludedPaths.contains(trimmed) else { return }
        config.excludedPaths.append(trimmed)
    }

    /// 移除一条排除路径。
    package func removeExcludedPath(_ path: String) {
        config.excludedPaths.removeAll { $0 == path }
    }

    /// 清空损坏配置造成的错误，恢复内存中的默认值供用户再次保存。
    package func resetToDefault() {
        config = .default
        error = nil
        CompletionChime.isEnabled = config.soundEnabled
    }

    /// 立即执行一次强制只读试跑，结束后刷新摘要与代理状态。
    package func runOnceNow() async {
        guard !isRunningOnce else { return }
        isRunningOnce = true
        defer { isRunningOnce = false }
        do {
            try await scheduleAgent.runOnceNow()
            error = nil
            await refreshPendingPlan()
            await onPendingPlanChanged?(pendingPlan)
            await refreshAgentState()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func refreshPendingPlan() async {
        do {
            pendingPlan = try await engine.loadPendingPlan(home: home)
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func refreshAgentState() async {
        scheduleAgentState = await scheduleAgent.currentState()
    }

    private func normalizeUnknownPanels() {
        if config.defaultPanel == .unknown {
            config.defaultPanel = .auto
        }
        if config.schedule.panel == .unknown {
            config.schedule.panel = .auto
        }
    }
}
