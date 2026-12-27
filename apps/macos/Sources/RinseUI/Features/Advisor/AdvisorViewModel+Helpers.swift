import Foundation
import RinseContract

extension AdvisorViewModel {
    package func checkedTrashProposals(in result: AdvisorDiagnosisResult) -> [AdvisorProposal] {
        result.proposals.filter {
            $0.actionKind == .trashPath && !$0.isProtected && selectedProposalIDs.contains($0.id)
        }
    }

    package func checkedTrashBytes(in result: AdvisorDiagnosisResult) -> UInt64 {
        checkedTrashProposals(in: result).reduce(UInt64(0)) { $0 + $1.sizeBytes }
    }

    /// 构造基于当前真实系统快照的脱敏上下文包。
    package func buildContextPacket(from model: AppModel) -> AdvisorContextPacket {
        let home = model.status?.home ?? NSHomeDirectory()
        let maskHome = config.privacy.maskHomePath
        let mask: (String) -> String = { raw in
            maskHome ? DisplayFormat.abbreviatedHomePath(raw, home: home) : raw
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

    package func toggleProposalSelection(_ proposal: AdvisorProposal) {
        guard proposal.actionKind == .trashPath, !proposal.isProtected else { return }
        if selectedProposalIDs.contains(proposal.id) {
            selectedProposalIDs.remove(proposal.id)
        } else {
            selectedProposalIDs.insert(proposal.id)
        }
    }

    package func toggleProposalExpansion(_ proposalID: String) {
        if expandedProposalIDs.contains(proposalID) {
            expandedProposalIDs.remove(proposalID)
        } else {
            expandedProposalIDs.insert(proposalID)
        }
    }

    package func revealInFinder(_ path: String) {
        FinderActions.reveal(path: path)
    }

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

    func dismissToast() {
        activeToast = nil
    }

    package func startNewProviderDraft(preset: AIProviderPreset = .openRouter) {
        isCreatingNewProvider = true
        editingProviderDraft = AIProviderConfig.fromPreset(preset)
    }

    package func selectProviderForEditing(_ provider: AIProviderConfig) {
        isCreatingNewProvider = false
        editingProviderDraft = provider
    }

    func applyDefaultProposalState(for result: AdvisorDiagnosisResult) {
        for proposal in result.proposals
        where proposal.actionKind == .trashPath && !proposal.isProtected && proposal.isSelectedByDefault {
            selectedProposalIDs.insert(proposal.id)
        }
        if let firstID = result.proposals.first?.id {
            expandedProposalIDs.insert(firstID)
        }
    }

    // MARK: 清理页智能顾问状态（跨页保留）

    func syncScanAdvisor(for scanTimestamp: UInt64) {
        guard let existing = scanAdvisorTimestamp, existing != scanTimestamp else { return }
        scanAdvisorTask?.cancel()
        scanAdvisorTask = nil
        singleFindingTask?.cancel()
        singleFindingTask = nil
        isAnalyzingScanAdvisor = false
        isScanAdvisorPanelOpen = false
        analyzingSingleFindingID = nil
        singleFindingError = nil
        scanAdvisorStripState = nil
        scanAdvisorTimestamp = nil
    }

    func toggleScanAdvisorAnalysis(
        for scan: CompletedScan,
        deltasByFindingID: [String: ScanFindingDelta]? = nil
    ) {
        if isAnalyzingScanAdvisor {
            scanAdvisorTask?.cancel()
            scanAdvisorTask = nil
            isAnalyzingScanAdvisor = false
            return
        }
        let timestamp = scan.plan.generatedAtUnix
        if scanAdvisorTimestamp == timestamp, case .ready = scanAdvisorStripState {
            isScanAdvisorPanelOpen.toggle()
            return
        }
        scanAdvisorTimestamp = timestamp
        guard hasConfiguredProvider else {
            scanAdvisorStripState = .unconfigured
            isScanAdvisorPanelOpen = true
            return
        }
        startScanAdvisorAnalysis(for: scan, deltasByFindingID: deltasByFindingID)
    }

    func startScanAdvisorAnalysis(
        for scan: CompletedScan,
        deltasByFindingID: [String: ScanFindingDelta]? = nil
    ) {
        scanAdvisorTask?.cancel()
        let timestamp = scan.plan.generatedAtUnix
        scanAdvisorTimestamp = timestamp
        isAnalyzingScanAdvisor = true
        let packet = ScanAdvisorPacketBuilder.make(
            from: scan,
            deltasByFindingID: deltasByFindingID
        )
        scanAdvisorTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let result = try await self.analyzeScanFindings(packet: packet)
                guard !Task.isCancelled, self.scanAdvisorTimestamp == timestamp else { return }
                self.isAnalyzingScanAdvisor = false
                self.scanAdvisorStripState = .ready(result)
                self.isScanAdvisorPanelOpen = true
            } catch {
                guard !Task.isCancelled, self.scanAdvisorTimestamp == timestamp else { return }
                self.isAnalyzingScanAdvisor = false
                self.scanAdvisorStripState = .failed(error.localizedDescription)
                self.isScanAdvisorPanelOpen = true
            }
        }
    }

    /// 针对单条清理候选抽样一层子目录元数据并原地深度诊断，结果直接回填当前扫描的顾问缓存。
    func startSingleFindingDiagnosis(
        _ finding: Finding,
        scan: CompletedScan,
        category: ScanResultCategory
    ) {
        singleFindingTask?.cancel()
        singleFindingError = nil
        guard hasConfiguredProvider else {
            singleFindingError = "请先前往「顾问」配置模型供应商后再使用单条深度诊断。"
            return
        }
        let timestamp = scan.plan.generatedAtUnix
        if scanAdvisorTimestamp != timestamp {
            scanAdvisorTimestamp = timestamp
        }
        analyzingSingleFindingID = finding.id
        let home = scan.home
        let categoryTitle = category.title
        singleFindingTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let packet = await Task.detached(priority: .userInitiated) {
                ScanFindingMetadataSampler.sample(
                    finding: finding,
                    home: home,
                    categoryTitle: categoryTitle
                )
            }.value
            guard !Task.isCancelled else { return }
            do {
                let advice = try await self.analyzeSingleScanFinding(packet: packet)
                guard !Task.isCancelled, self.scanAdvisorTimestamp == timestamp else { return }
                self.analyzingSingleFindingID = nil
                self.mergeSingleFindingAdvice(advice)
            } catch {
                guard !Task.isCancelled else { return }
                self.analyzingSingleFindingID = nil
                self.singleFindingError = error.localizedDescription
            }
        }
    }

    private func mergeSingleFindingAdvice(_ advice: ScanFindingAdvice) {
        if case .ready(let existing) = scanAdvisorStripState {
            var updatedMap = existing.adviceByFindingID
            updatedMap[advice.findingID] = advice
            scanAdvisorStripState = .ready(
                ScanAdvisorResult(
                    summary: existing.summary,
                    adviceByFindingID: updatedMap
                )
            )
        } else {
            scanAdvisorStripState = .ready(
                ScanAdvisorResult(
                    summary: "已完成单项深度诊断，点击顶部「智能顾问」可获取全量策略评估。",
                    adviceByFindingID: [advice.findingID: advice]
                )
            )
        }
    }

    /// 收起右侧顾问栏：若已有分析结果则保留缓存与行内副标题，再次点顶部按钮秒开不重算。
    func dismissScanAdvisor() {
        isScanAdvisorPanelOpen = false
        if case .ready = scanAdvisorStripState {
            return
        }
        scanAdvisorStripState = nil
    }
}
