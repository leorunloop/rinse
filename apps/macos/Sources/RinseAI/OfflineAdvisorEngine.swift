import Foundation
import RinseContract

/// 零网络、确定性的内置离线顾问引擎。
///
/// 在用户尚未配置任何云端/本机模型、或主动选择「仅离线规则（默认）」时兜底工作，
/// 直接消费脱敏后的 `AdvisorContextPacket` 生成诚实、可执行的诊断结论与提案。
package enum OfflineAdvisorEngine {
    /// 基于当前系统只读快照执行一次离线启发式诊断。
    package static func diagnose(
        query: String,
        packet: AdvisorContextPacket,
        homePath: String
    ) -> AdvisorDiagnosisResult {
        let normalizedHome = homePath.hasSuffix("/") ? String(homePath.dropLast()) : homePath
        let safeFindings = Array(
            packet.topFindings.filter { $0.risk.lowercased() == "safe" }.prefix(4)
        )
        let cautionFindings = Array(
            packet.topFindings.filter { $0.risk.lowercased() != "safe" }.prefix(2)
        )

        let proposals = buildProposals(
            safeFindings: safeFindings,
            cautionFindings: cautionFindings,
            packet: packet,
            homePath: normalizedHome
        )
        let safeBytes = safeFindings.reduce(UInt64(0)) { $0 + $1.bytes }
        let cautionBytes = cautionFindings.reduce(UInt64(0)) { $0 + $1.bytes }
        let slices = buildSlices(
            safeBytes: safeBytes,
            cautionBytes: cautionBytes,
            purgeableBytes: packet.diskPurgeableBytes
        )
        let totalAttributed = slices.reduce(UInt64(0)) { $0 + $1.bytes }
        let summary = buildSummary(
            query: query,
            safeCount: safeFindings.count,
            hasFullDiskAccess: packet.hasFullDiskAccess
        )

        return AdvisorDiagnosisResult(
            query: query,
            providerLabel: "仅离线规则（默认）",
            reclaimableBytes: safeBytes,
            totalAttributedBytes: max(totalAttributed, safeBytes),
            summary: summary,
            slices: slices,
            proposals: proposals,
            redactedPayloadJSON: packet.prettyPrintedJSON()
        )
    }

    private static func buildProposals(
        safeFindings: [AdvisorContextPacket.FindingDigest],
        cautionFindings: [AdvisorContextPacket.FindingDigest],
        packet: AdvisorContextPacket,
        homePath: String
    ) -> [AdvisorProposal] {
        var proposals: [AdvisorProposal] = safeFindings.map { finding in
            let expanded = expandPath(finding.displayPath, homePath: homePath)
            let isExcluded = isPathExcluded(finding.displayPath, excluded: packet.excludedPaths)
            return AdvisorProposal(
                id: finding.id,
                title: finding.displayPath,
                path: expanded,
                sizeBytes: finding.bytes,
                actionKind: isExcluded ? .addExclusion : .trashPath,
                riskLabel: isExcluded ? "已排除" : "安全",
                isCaution: false,
                isProtected: isExcluded,
                isSelectedByDefault: !isExcluded,
                lastAccessedText: "基于最近扫描",
                sourceText: finding.targetName,
                guardStatusText: isExcluded ? "位于全局排除列表" : "白名单通过",
                rationale:
                    "属于「\(finding.targetName)」常规缓存或产物，移入废纸篓不影响主程序数据，必要时可一键撤销。"
            )
        }

        proposals.append(
            contentsOf: cautionFindings.map { finding in
                AdvisorProposal(
                    id: finding.id,
                    title: finding.displayPath,
                    path: expandPath(finding.displayPath, homePath: homePath),
                    sizeBytes: finding.bytes,
                    actionKind: .addExclusion,
                    riskLabel: "谨慎",
                    isCaution: true,
                    isProtected: true,
                    isSelectedByDefault: false,
                    lastAccessedText: "需人工核验",
                    sourceText: finding.targetName,
                    guardStatusText: "离线护栏默认保护",
                    rationale:
                        "该目录被标记为谨慎级（「\(finding.targetName)」），建议先在 Finder 确认不再需要，或直接加入排除列表避免误清。"
                )
            }
        )

        if let memoryProposal = buildMemoryProposal(from: packet) {
            proposals.append(memoryProposal)
        }

        if proposals.isEmpty {
            proposals.append(
                AdvisorProposal(
                    title: "前往「空间」页扫描主目录以定位大占用目录",
                    path: nil,
                    sizeBytes: 0,
                    actionKind: .openSpace,
                    riskLabel: "建议",
                    isCaution: false,
                    isProtected: true,
                    isSelectedByDefault: false,
                    lastAccessedText: "尚未发现待清理缓存",
                    sourceText: "离线启发式规则",
                    guardStatusText: "只读引导",
                    rationale:
                        "当前尚未加载近期缓存扫描结果或已无明显常规垃圾。建议在「空间」页透视大文件与久未变动目录，或配置外部模型做更深入归因。"
                )
            )
        }

        return proposals
    }

    private static func buildMemoryProposal(from packet: AdvisorContextPacket) -> AdvisorProposal? {
        guard packet.memoryPressure != "normal" || packet.swapUsedBytes >= 1_000_000_000,
            let topProcess = packet.topMemoryProcesses.first
        else {
            return nil
        }
        return AdvisorProposal(
            title: "留意高内存占用进程：\(topProcess.name)",
            path: nil,
            sizeBytes: topProcess.memoryBytes,
            actionKind: .manualGuidance,
            riskLabel: "建议",
            isCaution: false,
            isProtected: true,
            isSelectedByDefault: false,
            lastAccessedText: "当前活跃",
            sourceText: "内存只读采样",
            guardStatusText: "非删除类指引",
            rationale:
                "当前内存压力为「\(packet.memoryPressure)」，\(topProcess.name) 常驻占用较高。若当前无需使用，退出该应用可更快缓解内存压力。"
        )
    }

    private static func buildSlices(
        safeBytes: UInt64,
        cautionBytes: UInt64,
        purgeableBytes: UInt64
    ) -> [AdvisorAttributionSlice] {
        var slices: [AdvisorAttributionSlice] = []
        if safeBytes > 0 {
            slices.append(AdvisorAttributionSlice(id: "safe", title: "可安全清理缓存", bytes: safeBytes))
        }
        if cautionBytes > 0 {
            slices.append(AdvisorAttributionSlice(id: "caution", title: "需确认目录", bytes: cautionBytes))
        }
        if purgeableBytes > 0 {
            slices.append(
                AdvisorAttributionSlice(
                    id: "purgeable",
                    title: "系统可清除空间",
                    bytes: purgeableBytes
                )
            )
        }
        return slices
    }

    private static func buildSummary(
        query: String,
        safeCount: Int,
        hasFullDiskAccess: Bool
    ) -> String {
        let fdaHint = hasFullDiskAccess ? "" : "（当前未授予完全磁盘访问，部分系统目录未纳入统计）"
        if safeCount > 0 {
            return "已针对「\(query)」完成离线规则分析：筛选出 \(safeCount) 项可安全移入废纸篓的候选目标\(fdaHint)。"
        }
        return "已针对「\(query)」完成离线规则分析：暂未发现可直接清理的常规缓存，已为你生成下一步排查建议\(fdaHint)。"
    }

    private static func expandPath(_ displayPath: String, homePath: String) -> String {
        if displayPath == "~" { return homePath }
        if displayPath.hasPrefix("~/") {
            return homePath + String(displayPath.dropFirst())
        }
        return displayPath
    }

    private static func isPathExcluded(_ displayPath: String, excluded: [String]) -> Bool {
        excluded.contains { rule in
            displayPath == rule || displayPath.hasPrefix(rule + "/")
        }
    }
}
