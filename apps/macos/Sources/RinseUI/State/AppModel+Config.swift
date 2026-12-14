import RinseContract

extension AppModel {
    /// 启动时读取配置，并把提示音开关同步给现有 `@AppStorage`。
    package func loadConfig() async {
        guard engineIncompatibilityMessage == nil else { return }
        if status == nil {
            await refreshStatus()
        }
        guard let home = status?.home else { return }
        do {
            let loaded = try await engine.loadConfig(home: home)
            await adoptSavedConfig(loaded)
            await reconcilePendingPlanAfterConfig()
        } catch {
            configError = error.localizedDescription
        }
    }

    /// 扫描根取内核报告的 home（它认 `RINSE_HOME`），不另外去问系统；还没读到过就现读一次。
    func scanRoot() async throws -> String {
        if let home = status?.home {
            return home
        }
        return try await engine.status().home
    }

    /// 接收设置窗或菜单栏保存后的配置，并同步所有常驻消费者。
    package func adoptSavedConfig(_ saved: RinseConfig) async {
        config = saved
        CompletionChime.isEnabled = saved.soundEnabled
        panel = saved.defaultPanel.panelChoice
        configError = nil
        await space.reconcileExclusions(saved.excludedPaths)
        await refreshPendingPlan()
    }

    /// 菜单栏提示音开关：先持久化，再统一广播给设置窗与主窗口。
    package func setSoundEnabled(_ enabled: Bool) async {
        guard let home = status?.home else {
            configError = "暂时无法确定用户目录，提示音设置未保存"
            return
        }
        var updated = config
        updated.soundEnabled = enabled
        do {
            let saved = try await engine.saveConfig(home: home, config: updated)
            await adoptSavedConfig(saved)
        } catch {
            configError = error.localizedDescription
        }
    }

    /// 把一条路径加入全局排除列表，并立即原子保存。
    @discardableResult
    package func excludePath(_ path: String) async -> String? {
        guard let home = status?.home else {
            return "暂时无法确定用户目录，排除路径未保存"
        }
        // 设置窗与主窗口各自持有快照；先读回最新配置，避免右键排除覆盖刚保存的设置。
        var updated = (try? await engine.loadConfig(home: home)) ?? config
        if !updated.excludedPaths.contains(path) {
            updated.excludedPaths.append(path)
        }
        do {
            let saved = try await engine.saveConfig(home: home, config: updated)
            await adoptSavedConfig(saved)
            return nil
        } catch {
            configError = error.localizedDescription
            return error.localizedDescription
        }
    }
}

private extension DefaultPanelPreference {
    var panelChoice: PanelChoice {
        switch self {
        case .auto, .unknown: .auto
        case .quick: .quick
        case .standard: .standard
        case .heavy: .heavy
        case .delicate: .delicate
        }
    }
}
