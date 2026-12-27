import Foundation
import Observation
import RinseContract

/// 顾问页状态机：管理模型配置、钥匙串读写、脱敏上下文构建、多轮对话流、本地会话历史与提案勾选。
///
/// 全部网络与钥匙串能力经由 ``AdvisorGateway``、``AdvisorConfigStore``、
/// ``AdvisorCredentialStore`` 注入，测试时可完全离线驱动。
@MainActor
@Observable
package final class AdvisorViewModel {
    /// 当前持久化中的非敏感顾问配置。
    package var config: AdvisorConfig
    /// 是否正处于 `< 模型管理` 二级子页。
    package private(set) var isManagingProviders = false
    /// 当前会话的消息流（空时展示居中欢迎态）。
    package private(set) var messages: [AdvisorChatMessage] = []
    /// 本地持久化的历史会话列表（按更新时间倒序）。
    package private(set) var historySessions: [AdvisorConversationSession] = []
    /// 当前正在查看或进行的会话 ID。
    package private(set) var activeSessionID: String?
    /// 当前在后台或前台进行推理的会话 ID 集合。
    package private(set) var diagnosingSessionIDs: Set<String> = []
    /// 当前推理已耗时秒数（供行内等宽计时器展示）。
    package private(set) var elapsedSeconds = 0
    /// 入口页与对话底栏共用的提问输入框文本。
    package var queryText = ""
    /// 已勾选准备移入废纸篓的提案 ID 集合。
    package var selectedProposalIDs: Set<String> = []
    /// 在对话卡内已展开查看 AI 决策依据的提案 ID 集合。
    package var expandedProposalIDs: Set<String> = []
    /// 正在编辑或新建的供应商草稿；非空时右侧展示编辑面板。
    package var editingProviderDraft: AIProviderConfig?
    /// 是否处于新建供应商模式（否则为编辑既有供应商）。
    package var isCreatingNewProvider = false
    /// 统一顶部悬浮轻提示状态（挂载于 `AdvisorView` 的 `FloatingToast`）。
    var activeToast: FloatingToastItem?
    /// 是否正在通过既有安全链路移入废纸篓。
    package private(set) var isApplyingTrash = false
    /// 清理页智能顾问的内联条状态（随 `AdvisorViewModel` 跨页保留，仅在新扫描或手动收起时重置）。
    var scanAdvisorStripState: ScanAdvisorStrip.StateKind?
    /// 清理页右侧「智能顾问」检视栏是否展开（收起时保留行内副标题与分析缓存）。
    var isScanAdvisorPanelOpen = false
    /// 清理页智能顾问是否正在后台或前台分析。
    var isAnalyzingScanAdvisor = false
    /// 与 `scanAdvisorStripState` 绑定的扫描时间戳；用于识别新扫描并失效旧结果。
    var scanAdvisorTimestamp: UInt64?
    var scanAdvisorTask: Task<Void, Never>?
    /// 清理页单条深度诊断正在处理的 findingID。
    var analyzingSingleFindingID: String?
    /// 清理页单条深度诊断最近一次错误信息。
    var singleFindingError: String?
    var singleFindingTask: Task<Void, Never>?

    private let gateway: any AdvisorGateway
    private let configStore: any AdvisorConfigStore
    private let credentialStore: any AdvisorCredentialStore
    private let historyStore: any AdvisorHistoryStore
    private let entitlementGate: any EntitlementGate
    private var runningTasks: [String: Task<Void, Never>] = [:]
    private var diagnosingStartDates: [String: Date] = [:]
    private var elapsedTask: Task<Void, Never>?

    package init(
        gateway: any AdvisorGateway = NoopAdvisorGateway(),
        configStore: any AdvisorConfigStore = InMemoryAdvisorConfigStore(),
        credentialStore: any AdvisorCredentialStore = InMemoryAdvisorCredentialStore(),
        historyStore: any AdvisorHistoryStore = FileAdvisorHistoryStore(),
        entitlementGate: any EntitlementGate = FreeBetaEntitlementGate()
    ) {
        self.gateway = gateway
        self.configStore = configStore
        self.credentialStore = credentialStore
        self.historyStore = historyStore
        self.entitlementGate = entitlementGate
        config = configStore.load()
        historySessions = historyStore.load()
    }

    /// 当前展示的会话是否正在推理。
    package var isDiagnosing: Bool {
        guard let activeSessionID else { return false }
        return diagnosingSessionIDs.contains(activeSessionID)
    }

    /// 当前是否存在进行中或已有的对话记录。
    package var hasConversation: Bool {
        !messages.isEmpty || isDiagnosing
    }

    /// 等宽格式化的已耗时文本（如 `00:02`）。
    package var elapsedTimeText: String {
        let minutes = elapsedSeconds / 60
        let seconds = elapsedSeconds % 60
        return String(format: "%02d:%02d", minutes, seconds)
    }

    package func loadRawKey(for providerID: String) -> String {
        credentialStore.loadKey(for: providerID) ?? ""
    }

    package func selectActiveProvider(_ providerID: String) {
        config.activeProviderID = providerID
        persistConfig()
    }

    package func updateConfig(_ mutate: (inout AdvisorConfig) -> Void) {
        mutate(&config)
        persistConfig()
    }

    package func openProvidersManager(
        creatingNew: Bool = false,
        preset: AIProviderPreset = .openRouter
    ) {
        if creatingNew {
            startNewProviderDraft(preset: preset)
        } else if let active = config.activeProvider {
            selectProviderForEditing(active)
        } else if let first = config.providers.first {
            selectProviderForEditing(first)
        } else {
            startNewProviderDraft(preset: preset)
        }
        isManagingProviders = true
    }

    package func saveProvider(_ provider: AIProviderConfig, apiKey: String) throws {
        var cleaned = provider
        cleaned.displayName = cleaned.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.displayName.isEmpty { cleaned.displayName = cleaned.preset.title }
        cleaned.baseURL = cleaned.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        cleaned.modelID = cleaned.modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        cleaned.fastModelID = cleaned.fastModelID.trimmingCharacters(in: .whitespacesAndNewlines)

        try credentialStore.saveKey(apiKey, for: cleaned.id)
        if let index = config.providers.firstIndex(where: { $0.id == cleaned.id }) {
            config.providers[index] = cleaned
        } else {
            config.providers.append(cleaned)
            config.activeProviderID = cleaned.id
        }
        try configStore.save(config)
        isCreatingNewProvider = false
        editingProviderDraft = cleaned
    }

    package func deleteProvider(id: String) {
        config.providers.removeAll { $0.id == id }
        if config.activeProviderID == id {
            config.activeProviderID = config.providers.first?.id ?? ""
        }
        if editingProviderDraft?.id == id {
            editingProviderDraft = config.providers.first
            isCreatingNewProvider = false
        }
        try? credentialStore.deleteKey(for: id)
        persistConfig()
    }

    package func testConnection(provider: AIProviderConfig, apiKey: String) async -> AIConnectionTestResult {
        await gateway.testConnection(provider: provider, apiKey: apiKey)
    }

    package func fetchModels(provider: AIProviderConfig, apiKey: String) async throws -> [String] {
        try await gateway.fetchModels(provider: provider, apiKey: apiKey)
    }

    package func analyzeSpace(packet: SpaceAnalysisPacket) async throws -> [SpaceEntryVerdict] {
        let activeProvider = config.activeProvider
        let apiKey = activeProvider.flatMap { credentialStore.loadKey(for: $0.id) }
        return try await gateway.analyzeSpace(packet: packet, provider: activeProvider, apiKey: apiKey)
    }

    package var hasConfiguredProvider: Bool {
        config.activeProvider != nil
    }

    package func analyzeDuplicates(
        packet: SpaceDuplicateAnalysisPacket
    ) async throws -> [SpaceDuplicateGroupVerdict] {
        let activeProvider = config.activeProvider
        let apiKey = activeProvider.flatMap { credentialStore.loadKey(for: $0.id) }
        return try await gateway.analyzeDuplicates(packet: packet, provider: activeProvider, apiKey: apiKey)
    }

    package func analyzeScanFindings(
        packet: ScanAdvisorPacket
    ) async throws -> ScanAdvisorResult {
        let activeProvider = config.activeProvider
        let apiKey = activeProvider.flatMap { credentialStore.loadKey(for: $0.id) }
        return try await gateway.analyzeScanFindings(packet: packet, provider: activeProvider, apiKey: apiKey)
    }

    package func analyzeSingleScanFinding(
        packet: ScanSingleFindingPacket
    ) async throws -> ScanFindingAdvice {
        let activeProvider = config.activeProvider
        let apiKey = activeProvider.flatMap { credentialStore.loadKey(for: $0.id) }
        return try await gateway.analyzeSingleScanFinding(packet: packet, provider: activeProvider, apiKey: apiKey)
    }

    /// 发起一次单页对话诊断（按会话 ID 独立运行；新建或切换会话不中断后台推理）。
    package func startDiagnosis(
        query: String? = nil,
        displayText: String? = nil,
        appendUserMessage: Bool = true,
        model: AppModel
    ) {
        guard entitlementGate.isUnlocked(.aiAdvisor) else { return }
        let resolvedQuery = (query ?? queryText).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !resolvedQuery.isEmpty else { return }
        guard let activeProvider = config.activeProvider else {
            showToast(tone: .neutral, message: "请先配置模型供应商后再发起顾问诊断。")
            openProvidersManager(creatingNew: config.providers.isEmpty)
            return
        }
        let visibleQuery = (displayText ?? resolvedQuery).trimmingCharacters(in: .whitespacesAndNewlines)
        let packet = buildContextPacket(from: model)
        let home = model.status?.home ?? NSHomeDirectory()
        let apiKey = credentialStore.loadKey(for: activeProvider.id)

        dismissToast()
        queryText = ""
        let sessionID = activeSessionID ?? UUID().uuidString.lowercased()
        activeSessionID = sessionID
        runningTasks[sessionID]?.cancel()
        if appendUserMessage {
            messages.append(AdvisorChatMessage(role: .user, text: visibleQuery, query: resolvedQuery))
            upsertHistorySession(id: sessionID, messages: messages)
        }
        diagnosingSessionIDs.insert(sessionID)
        diagnosingStartDates[sessionID] = Date()
        elapsedSeconds = 0
        ensureElapsedTimerRunning()

        runningTasks[sessionID] = Task { [weak self] in
            guard let self else { return }
            do {
                let result = try await self.gateway.diagnose(
                    query: resolvedQuery,
                    packet: packet,
                    homePath: home,
                    provider: activeProvider,
                    apiKey: apiKey
                )
                guard !Task.isCancelled else { return }
                self.finishRunningTask(for: sessionID)
                let reply = AdvisorChatMessage(
                    role: .assistant,
                    text: result.summary,
                    query: resolvedQuery,
                    result: result
                )
                self.appendMessage(reply, to: sessionID)
                if self.activeSessionID == sessionID {
                    self.applyDefaultProposalState(for: result)
                }
            } catch {
                self.finishRunningTask(for: sessionID)
                let isCancelled =
                    error is CancellationError
                    || (error as? URLError)?.code == .cancelled
                    || (error as NSError).code == NSURLErrorCancelled
                    || Task.isCancelled
                if isCancelled { return }
                let errorMessage = AdvisorChatMessage(
                    role: .error,
                    text: error.localizedDescription,
                    query: resolvedQuery
                )
                self.appendMessage(errorMessage, to: sessionID)
            }
        }
    }

    /// 移除失败错误提示并原地重试该条提问（避免残留旧错误行与重复提问气泡）。
    package func retryErrorMessage(_ message: AdvisorChatMessage, model: AppModel) {
        messages.removeAll { $0.id == message.id }
        if let sessionID = activeSessionID {
            upsertHistorySession(id: sessionID, messages: messages)
        }
        let hasPrecedingUserQuery = messages.last?.role == .user
        startDiagnosis(
            query: message.query,
            appendUserMessage: !hasPrecedingUserQuery,
            model: model
        )
    }

    package func stopDiagnosis() {
        if let sessionID = activeSessionID {
            cancelRunningTask(for: sessionID)
        }
    }

    package func startNewConversation() {
        elapsedSeconds = 0
        activeSessionID = nil
        messages.removeAll()
        selectedProposalIDs.removeAll()
        expandedProposalIDs.removeAll()
        queryText = ""
        dismissToast()
    }

    /// 切换回某条本地历史会话（后台仍在推理的会话无缝接续）。
    package func selectSession(_ session: AdvisorConversationSession) {
        let latest = historySessions.first(where: { $0.id == session.id }) ?? session
        activeSessionID = latest.id
        messages = latest.messages
        selectedProposalIDs.removeAll()
        expandedProposalIDs.removeAll()
        for message in latest.messages {
            if let result = message.result {
                applyDefaultProposalState(for: result)
            }
        }
        dismissToast()
        syncElapsedSecondsForActiveSession()
    }

    /// 删除单条历史会话（同步取消该会话未完成的后台推理）。
    package func deleteSession(id: String) {
        cancelRunningTask(for: id)
        historySessions.removeAll { $0.id == id }
        persistHistory()
        if activeSessionID == id {
            startNewConversation()
        }
    }

    /// 清空全部本地历史会话。
    package func clearHistory() {
        for task in runningTasks.values { task.cancel() }
        runningTasks.removeAll()
        diagnosingSessionIDs.removeAll()
        diagnosingStartDates.removeAll()
        stopElapsedTimer()
        historySessions.removeAll()
        persistHistory()
        if activeSessionID != nil {
            startNewConversation()
        }
    }

    package func returnFromProviders() {
        dismissToast()
        isManagingProviders = false
    }

    package func applyCheckedTrashProposals(in result: AdvisorDiagnosisResult, using model: AppModel) async {
        let checked = checkedTrashProposals(in: result)
        guard !checked.isEmpty, !isApplyingTrash else { return }
        let findingMap = Dictionary(
            (model.lastScan?.plan.findings ?? []).map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let items: [ApplyItem] = checked.compactMap { proposal -> ApplyItem? in
            guard let finding = findingMap[proposal.id] else { return nil }
            return ApplyItem(
                findingID: finding.id,
                path: finding.path,
                bytes: finding.bytes,
                risk: finding.risk,
                categoryID: finding.kind.rawValue
            )
        }
        guard !items.isEmpty else {
            showToast(tone: .neutral, message: "请先在「清理」页完成一次扫描，再通过废纸篓安全执行。")
            return
        }
        isApplyingTrash = true
        await model.applyClean(scopeLabel: "智能顾问", items: items)
        isApplyingTrash = false
        selectedProposalIDs.subtract(items.map(\.findingID))
        showToast(tone: .success, message: "已将 \(items.count) 项移入废纸篓，可在「清理」页随时撤销。")
    }

    private func appendMessage(_ message: AdvisorChatMessage, to sessionID: String) {
        if activeSessionID == sessionID {
            messages.append(message)
            upsertHistorySession(id: sessionID, messages: messages)
        } else if let existing = historySessions.first(where: { $0.id == sessionID }) {
            upsertHistorySession(id: sessionID, messages: existing.messages + [message])
        }
    }

    private func upsertHistorySession(id sessionID: String, messages sessionMessages: [AdvisorChatMessage]) {
        guard !sessionMessages.isEmpty else { return }
        let title = sessionMessages.first(where: { $0.role == .user })?.text ?? "顾问诊断"
        let updated = AdvisorConversationSession(
            id: sessionID,
            title: title,
            updatedAt: Date(),
            messages: sessionMessages
        )
        historySessions.removeAll { $0.id == sessionID }
        historySessions.insert(updated, at: 0)
        if historySessions.count > FileAdvisorHistoryStore.maxSessions {
            historySessions = Array(historySessions.prefix(FileAdvisorHistoryStore.maxSessions))
        }
        persistHistory()
    }

    private func cancelRunningTask(for sessionID: String) {
        runningTasks[sessionID]?.cancel()
        finishRunningTask(for: sessionID)
    }

    private func finishRunningTask(for sessionID: String) {
        runningTasks.removeValue(forKey: sessionID)
        diagnosingSessionIDs.remove(sessionID)
        diagnosingStartDates.removeValue(forKey: sessionID)
        if diagnosingSessionIDs.isEmpty {
            stopElapsedTimer()
        }
        syncElapsedSecondsForActiveSession()
    }

    private func syncElapsedSecondsForActiveSession() {
        guard let activeSessionID, let startedAt = diagnosingStartDates[activeSessionID] else {
            elapsedSeconds = 0
            return
        }
        elapsedSeconds = max(0, Int(Date().timeIntervalSince(startedAt)))
    }

    private func ensureElapsedTimerRunning() {
        guard elapsedTask == nil else { return }
        elapsedTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self, !self.diagnosingSessionIDs.isEmpty else { break }
                self.syncElapsedSecondsForActiveSession()
            }
        }
    }

    private func stopElapsedTimer() {
        elapsedTask?.cancel()
        elapsedTask = nil
    }

    private func persistConfig() {
        try? configStore.save(config)
    }

    private func persistHistory() {
        try? historyStore.save(historySessions)
    }
}
