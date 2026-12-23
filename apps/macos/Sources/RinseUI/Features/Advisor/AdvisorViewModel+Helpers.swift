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
            guard maskHome else { return raw }
            let trimmedHome = home.hasSuffix("/") ? String(home.dropLast()) : home
            if raw == trimmedHome { return "~" }
            if raw.hasPrefix(trimmedHome + "/") { return "~" + String(raw.dropFirst(trimmedHome.count)) }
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
}
