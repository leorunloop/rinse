import Foundation
import Observation
import RinseContract

/// 顾问页状态机：管理模型配置、钥匙串读写、脱敏上下文构建、诊断执行与提案勾选。
///
/// 全部网络与钥匙串能力经由 ``AdvisorGateway``、``AdvisorConfigStore``、
/// ``AdvisorCredentialStore`` 注入，测试时可完全离线驱动。
@MainActor
@Observable
package final class AdvisorViewModel {
    /// 顾问页当前所处阶段。
    package enum Phase: Equatable, Sendable {
        /// 一级入口态（显示顶栏五段导航胶囊）。
        case intro
        /// 模型与供应商管理二级子页（顶栏切为 `< 顾问`）。
        case providers
        /// 正在执行诊断（二级子页，隐藏顶栏导航胶囊）。
        case diagnosing(query: String)
        /// 诊断结果浏览态（二级子页，顶栏切为 `< 顾问`）。
        case result(AdvisorDiagnosisResult)
        /// 诊断失败态（保留入口导航，展示可读错误与重试）。
        case failed(query: String, message: String)
    }

    /// 入口页内置的八类高频场景（左卡症状诊断、右卡专项决策）。
    package static let defaultScenarios: [AdvisorScenario] = [
        AdvisorScenario(
            id: "disk-growth",
            title: "磁盘最近涨得很快",
            detail: "空间占用归因",
            symbol: "internaldrive",
            prompt: "磁盘空间最近占用明显增多，请分析主要占用来源并给出可安全清理的建议。",
            group: .symptom
        ),
        AdvisorScenario(
            id: "mac-slow",
            title: "电脑感觉发卡",
            detail: "内存压力与进程",
            symbol: "gauge.with.dots.needle.67percent",
            prompt: "Mac 最近运行偏卡，请结合当前内存压力、Swap 与高占用进程给出排查建议。",
            group: .symptom
        ),
        AdvisorScenario(
            id: "battery-drain",
            title: "合盖掉电偏快",
            detail: "后台唤醒排查",
            symbol: "battery.50percent",
            prompt: "合盖待机掉电偏快，请结合当前活跃高耗能进程给出后台唤醒排查建议。",
            group: .symptom
        ),
        AdvisorScenario(
            id: "app-crash",
            title: "应用频繁闪退",
            detail: ".ips 崩溃摘要",
            symbol: "exclamationmark.triangle",
            prompt: "部分应用近期频繁闪退，请结合系统健康状态给出排查方向与清理建议。",
            group: .symptom
        ),
        AdvisorScenario(
            id: "dev-cache",
            title: "AI 与开发缓存",
            detail: "Ollama / Xcode / Docker",
            symbol: "chevron.left.forwardslash.chevron.right",
            prompt: "请专项排查开发者与本地 AI 模型缓存（如 Xcode、Ollama、构建产物）并说明清理影响。",
            group: .specialty
        ),
        AdvisorScenario(
            id: "orphan-review",
            title: "孤立残留复核",
            detail: "已删应用的灰色目录",
            symbol: "folder.badge.questionmark",
            prompt: "请复核系统中可能存在的灰色缓存与孤立应用残留，区分可安全删除与应保留目录。",
            group: .specialty
        ),
        AdvisorScenario(
            id: "downloads-tidy",
            title: "下载与桌面整理",
            detail: "3 天缓冲 · 先预览",
            symbol: "tray.and.arrow.down",
            prompt: "请评估当前空间与缓存状况，并给出下载与桌面目录的安全整理建议。",
            group: .specialty
        ),
        AdvisorScenario(
            id: "system-data",
            title: "系统数据占用归因",
            detail: "快照 · 缓存 · 日志",
            symbol: "externaldrive.badge.questionmark",
            prompt: "macOS「系统数据」占用偏大，请结合当前扫描发现与可清除空间，归因主要来源并给出安全缩减建议。",
            group: .specialty
        ),
    ]

    /// 当前持久化中的非敏感顾问配置。
    package var config: AdvisorConfig
    /// 当前页面阶段。
    package private(set) var phase: Phase = .intro
    /// 入口页自定义提问输入框文本。
    package var queryText = ""
    /// 结果页已勾选准备移入废纸篓的提案 ID 集合。
    package var selectedProposalIDs: Set<String> = []
    /// 右侧检查器当前查看的提案 ID。
    package var inspectedProposalID: String?
    /// 是否正在展示脱敏载荷预览弹窗。
    package var isShowingPayloadSheet = false
    /// 正在编辑或新建的供应商草稿；非空时弹出配置弹窗。
    package var editingProviderDraft: AIProviderConfig?
    /// 是否处于新建供应商模式（否则为编辑既有供应商）。
    package var isCreatingNewProvider = false
    /// 统一顶部悬浮轻提示状态（挂载于 `AdvisorView` 的 `FloatingToast`）。
    var activeToast: FloatingToastItem?
    /// 是否正在通过既有安全链路移入废纸篓。
    package private(set) var isApplyingTrash = false

    private let gateway: any AdvisorGateway
    private let configStore: any AdvisorConfigStore
    private let credentialStore: any AdvisorCredentialStore
    private let entitlementGate: any EntitlementGate
    private var diagnosisTask: Task<Void, Never>?

    package init(
        gateway: any AdvisorGateway = NoopAdvisorGateway(),
        configStore: any AdvisorConfigStore = InMemoryAdvisorConfigStore(),
        credentialStore: any AdvisorCredentialStore = InMemoryAdvisorCredentialStore(),
        entitlementGate: any EntitlementGate = FreeBetaEntitlementGate()
    ) {
        self.gateway = gateway
        self.configStore = configStore
        self.credentialStore = credentialStore
        self.entitlementGate = entitlementGate
        config = configStore.load()
    }

    /// 当前诊断结果（仅在 `.result` 阶段非空）。
    package var currentResult: AdvisorDiagnosisResult? {
        if case .result(let result) = phase { return result }
        return nil
    }

    /// 当前右侧检查器选中的提案。
    package var inspectedProposal: AdvisorProposal? {
        guard let result = currentResult else { return nil }
        if let id = inspectedProposalID,
            let matched = result.proposals.first(where: { $0.id == id })
        {
            return matched
        }
        return result.proposals.first
    }

    /// 已勾选且可移入废纸篓的提案列表。
    package var checkedTrashProposals: [AdvisorProposal] {
        guard let result = currentResult else { return [] }
        return result.proposals.filter {
            $0.actionKind == .trashPath && !$0.isProtected && selectedProposalIDs.contains($0.id)
        }
    }

    /// 已勾选提案的合计字节数。
    package var checkedTrashBytes: UInt64 {
        checkedTrashProposals.reduce(UInt64(0)) { $0 + $1.sizeBytes }
    }

    /// 读取指定供应商脱敏后的密钥预览串。
    package func maskedKey(for providerID: String) -> String? {
        credentialStore.maskedKey(for: providerID)
    }

    /// 读取指定供应商的原始密钥（仅在弹窗编辑与发包时使用）。
    package func loadRawKey(for providerID: String) -> String {
        credentialStore.loadKey(for: providerID) ?? ""
    }

    /// 展示统一顶部轻提示；成功/中性默认 4 秒自动收起，错误常驻至手动关闭。
    func showToast(
        tone: FloatingToastTone,
        message: String,
        autoDismissSeconds: Double? = nil
    ) {
        let duration = autoDismissSeconds ?? (tone == .danger ? nil : 4.0)
        activeToast = FloatingToastItem(
            id: UUID().uuidString,
            tone: tone,
            message: message,
            autoDismissSeconds: duration
        )
    }

    /// 关闭当前顶部轻提示。
    func dismissToast() {
        activeToast = nil
    }

    /// 切换当前唯一激活的顾问引擎并立即落盘。
    package func selectActiveProvider(_ providerID: String) {
        config.activeProviderID = providerID
        persistConfig()
    }

    /// 更新隐私与外部接入配置并立即落盘。
    package func updateConfig(_ mutate: (inout AdvisorConfig) -> Void) {
        mutate(&config)
        persistConfig()
    }

    /// 进入主窗口内的模型与供应商管理二级子页。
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
            selectOfflineDefaultInManager()
        }
        phase = .providers
    }

    /// 在管理页左侧选中默认离线规则。
    package func selectOfflineDefaultInManager() {
        isCreatingNewProvider = false
        editingProviderDraft = nil
    }

    /// 在管理页右侧新建自定义供应商草稿。
    package func startNewProviderDraft(preset: AIProviderPreset = .openRouter) {
        isCreatingNewProvider = true
        editingProviderDraft = AIProviderConfig.fromPreset(preset)
    }

    /// 在管理页右侧选中既有供应商进行编辑。
    package func selectProviderForEditing(_ provider: AIProviderConfig) {
        isCreatingNewProvider = false
        editingProviderDraft = provider
    }

    /// 保存供应商非敏感配置与钥匙串密钥，并在新建时自动设为当前激活引擎。
    package func saveProvider(_ provider: AIProviderConfig, apiKey: String) throws {
        var cleaned = provider
        cleaned.displayName = cleaned.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.displayName.isEmpty {
            cleaned.displayName = cleaned.preset.title
        }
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

    /// 删除指定供应商及其钥匙串密钥。
    package func deleteProvider(id: String) {
        config.providers.removeAll { $0.id == id }
        if config.activeProviderID == id {
            config.activeProviderID = AdvisorConfig.offlineProviderID
        }
        if editingProviderDraft?.id == id {
            editingProviderDraft = config.providers.first
            isCreatingNewProvider = false
        }
        try? credentialStore.deleteKey(for: id)
        persistConfig()
    }

    /// 测试指定供应商配置与密钥的连通性。
    package func testConnection(
        provider: AIProviderConfig,
        apiKey: String
    ) async -> AIConnectionTestResult {
        await gateway.testConnection(provider: provider, apiKey: apiKey)
    }

    /// 拉取供应商 `/models` 列表。
    package func fetchModels(
        provider: AIProviderConfig,
        apiKey: String
    ) async throws -> [String] {
        try await gateway.fetchModels(provider: provider, apiKey: apiKey)
    }

    /// 复用当前激活引擎与钥匙串密钥，对空间透视上下文包执行 AI 判别。
    package func analyzeSpace(packet: SpaceAnalysisPacket) async throws -> [SpaceEntryVerdict] {
        let activeProvider = config.activeProvider
        let apiKey = activeProvider.flatMap { credentialStore.loadKey(for: $0.id) }
        return try await gateway.analyzeSpace(
            packet: packet,
            provider: activeProvider,
            apiKey: apiKey
        )
    }

    /// 复用当前激活引擎与钥匙串密钥，对重复文件组执行按组 AI 判别。
    package func analyzeDuplicates(
        packet: SpaceDuplicateAnalysisPacket
    ) async throws -> [SpaceDuplicateGroupVerdict] {
        let activeProvider = config.activeProvider
        let apiKey = activeProvider.flatMap { credentialStore.loadKey(for: $0.id) }
        return try await gateway.analyzeDuplicates(
            packet: packet,
            provider: activeProvider,
            apiKey: apiKey
        )
    }

    /// 构造基于当前真实系统快照的脱敏上下文包。
    package func buildContextPacket(from model: AppModel) -> AdvisorContextPacket {
        let home = model.status?.home ?? NSHomeDirectory()
        let maskHome = config.privacy.maskHomePath
        let mask: (String) -> String = { raw in
            guard maskHome else { return raw }
            let trimmedHome = home.hasSuffix("/") ? String(home.dropLast()) : home
            if raw == trimmedHome { return "~" }
            if raw.hasPrefix(trimmedHome + "/") {
                return "~" + String(raw.dropFirst(trimmedHome.count))
            }
            return raw
        }

        let findings: [AdvisorContextPacket.FindingDigest] = (model.lastScan?.plan.findings ?? [])
            .sorted { $0.bytes > $1.bytes }
            .prefix(20)
            .map { finding in
                AdvisorContextPacket.FindingDigest(
                    id: finding.id,
                    displayPath: mask(finding.path),
                    bytes: finding.bytes,
                    kind: finding.kind.rawValue,
                    risk: finding.risk.rawValue,
                    targetName: finding.note.isEmpty ? finding.kind.rawValue : finding.note
                )
            }

        let processes: [AdvisorContextPacket.ProcessDigest] = model.topMemoryProcesses
            .prefix(8)
            .map { entry in
                AdvisorContextPacket.ProcessDigest(
                    name: entry.name,
                    memoryBytes: entry.memoryBytes,
                    cpuPercent: entry.cpuPercent ?? 0
                )
            }

        return AdvisorContextPacket(
            diskTotalBytes: model.disk?.totalBytes ?? 0,
            diskUsedBytes: model.disk?.usedBytes ?? 0,
            diskAvailableBytes: model.disk?.importantAvailableBytes ?? 0,
            diskPurgeableBytes: model.disk?.purgeableBytes ?? 0,
            memoryTotalBytes: model.memory?.totalBytes ?? 0,
            memoryPressure: model.memory?.pressure.rawValue ?? "normal",
            swapUsedBytes: model.memory?.swapUsedBytes ?? 0,
            hasFullDiskAccess: model.fullDiskAccess == .granted,
            excludedPaths: model.config.excludedPaths.map(mask),
            topFindings: findings,
            topMemoryProcesses: processes
        )
    }

    /// 发起一次诊断（支持入口页默认触发、场景行点击或自定义提问）。
    package func startDiagnosis(query: String? = nil, model: AppModel) {
        guard entitlementGate.isUnlocked(.aiAdvisor) else { return }
        let resolvedQuery = (query ?? queryText).trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveQuery = resolvedQuery.isEmpty ? "全面检查当前磁盘与系统状态" : resolvedQuery
        let packet = buildContextPacket(from: model)
        let home = model.status?.home ?? NSHomeDirectory()
        let activeProvider = config.activeProvider
        let apiKey = activeProvider.flatMap { credentialStore.loadKey(for: $0.id) }

        diagnosisTask?.cancel()
        dismissToast()
        phase = .diagnosing(query: effectiveQuery)

        diagnosisTask = Task { [weak self] in
            guard let self else { return }
            do {
                let result = try await self.gateway.diagnose(
                    query: effectiveQuery,
                    packet: packet,
                    homePath: home,
                    provider: activeProvider,
                    apiKey: apiKey
                )
                guard !Task.isCancelled else { return }
                self.selectedProposalIDs = Set(
                    result.proposals
                        .filter { $0.actionKind == .trashPath && !$0.isProtected && $0.isSelectedByDefault }
                        .map(\.id)
                )
                self.inspectedProposalID = result.proposals.first?.id
                self.phase = .result(result)
            } catch is CancellationError {
                self.phase = .intro
            } catch {
                self.phase = .failed(query: effectiveQuery, message: error.localizedDescription)
                self.showToast(tone: .danger, message: error.localizedDescription)
            }
        }
    }

    /// 取消进行中的诊断或从结果态返回顾问首页。
    package func returnToIntro() {
        diagnosisTask?.cancel()
        diagnosisTask = nil
        dismissToast()
        phase = .intro
    }

    /// 切换某条可执行建议的勾选状态。
    package func toggleProposalSelection(_ proposal: AdvisorProposal) {
        guard proposal.actionKind == .trashPath, !proposal.isProtected else { return }
        if selectedProposalIDs.contains(proposal.id) {
            selectedProposalIDs.remove(proposal.id)
        } else {
            selectedProposalIDs.insert(proposal.id)
        }
    }

    /// 将勾选的废纸篓提案转交 Rinse 既有安全清理通道执行。
    package func applyCheckedTrashProposals(using model: AppModel) async {
        let checked = checkedTrashProposals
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

    /// 在 Finder 中定位选中提案的路径。
    package func revealInFinder(_ path: String) {
        FinderActions.reveal(path: path)
    }

    private func persistConfig() {
        try? configStore.save(config)
    }
}
