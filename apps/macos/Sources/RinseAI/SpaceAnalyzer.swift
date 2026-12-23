import Foundation
import RinseContract

/// 空间 AI 判别引擎：负责 Prompt 组装、JSON 响应解析、本地确定性硬护栏与离线启发式降级。
enum SpaceAnalyzer {
    private static let staleInstallerDays: UInt64 = 3
    private static let cachePathMarkers = [
        "/Library/Caches/",
        "/.cache/",
        "-updater/pending",
        "updater/pending",
    ]
    private static let installerExtensions = [".dmg", ".pkg", ".xip"]

    static let systemPrompt = """
        你是 macOS 磁盘空间决策顾问 Rinse。用户最反感「满屏都是需确认」。请充分利用 siblingNote、installedAppNames、topChildren、displayPath 和 tags 给出果断、有依据的判断：
        1. 严禁编造不存在的 entry_id，只针对输入 items 中出现的 entry_id 给出裁决。
        2. 优先果断判 delete 的明确类型（不要缩进 review）：
           - 缓存与更新器暂存包：`~/Library/Caches/`、`~/.cache/`、`*updater/pending`、`target`、`node_modules`、`DerivedData`、`.build` 等可自动重建内容（category 填 `"缓存与更新包"` 或 `"构建产物"`）。
           - 多版本旧包/旧内核：若 `siblingNote` 明确标出该项不是最新版本，而同系列已有更新版本（如 `Rinse-0.1.16..0.1.19.dmg`、`chrome-headless-shell` 旧版、`claude/versions/` 旧版），直接判 delete（category 填 `"旧版本"`），并点明最新保留项。
           - 已安装软件的安装包：`.dmg`/`.pkg`/`.xip` 对照 `installedAppNames` 已存在对应应用，或修改超过 3 天，直接判 delete（category 填 `"旧安装包"`）。
           - 已卸载应用残留：`~/Library/Application Support/`、`~/Library/Containers/` 中对照 `installedAppNames` 已不存在对应应用的目录（category 填 `"应用残留"`）。
        3. 若目录从 topChildren 可见混有个人源码/文档与构建产物，不得把父目录判 delete，判 review 并在 decision_hint 写明「点进目录只删其中的 target/node_modules 等产物」。
        4. 必须判 keep 的类型：个人文档/代码/照片、在用应用核心数据、钥匙串/证书/SSH/环境变量、受保护目录、仅存云端（dataless）的文件、多版本系列中的最新版（若仍在使用）。
        5. 只有确实无法从证据判断个人价值时才判 review，并且必须提供具体的 `decision_hint`（句式：「如果…可删；否则保留」）。
        6. 只返回一个合法 JSON 对象（不要额外 markdown 说明），结构如下：
        {
          "verdicts": [
            {
              "entry_id": 123,
              "verdict": "delete | keep | review",
              "category": "2-6字短分类，如 旧版本 / 旧安装包 / 缓存与更新包 / 构建产物 / 个人素材 / 模型权重",
              "what_is_it": "24字以内的中文说明这是什么",
              "impact": "40字以内的中文说明删了有什么后果或建议动作",
              "decision_hint": "review时必填：一句「如果…可删；否则保留」的条件",
              "can_rebuild": true
            }
          ]
        }
        """

    /// 无远程模型时的确定性离线启发式判别。
    static func analyzeOffline(packet: SpaceAnalysisPacket) -> [SpaceEntryVerdict] {
        packet.items.map { item in
            if let locked = localGuardVerdict(for: item, excludedPaths: packet.excludedPaths, offline: true) {
                return locked
            }
            if let superseded = supersededSiblingVerdict(for: item, offline: true) {
                return superseded
            }
            if item.tags.contains("buildArtifact") {
                return SpaceEntryVerdict(
                    entryID: item.entryID,
                    verdict: .delete,
                    whatIsIt: "代码或工具构建产物",
                    impact: "删除后下次编译或安装依赖会自动重建，不丢源码。",
                    canRebuild: true,
                    category: "构建产物",
                    isOfflineHeuristic: true
                )
            }
            if isCacheOrUpdaterPath(item.displayPath) {
                return SpaceEntryVerdict(
                    entryID: item.entryID,
                    verdict: .delete,
                    whatIsIt: "缓存或应用更新暂存文件",
                    impact: "属于可自动重新生成或重新下载的缓存，移入废纸篓不影响主程序。",
                    canRebuild: true,
                    category: "缓存与更新包",
                    isOfflineHeuristic: true
                )
            }
            if let installer = installerVerdict(
                for: item,
                installedAppNames: packet.installedAppNames,
                offline: true
            ) {
                return installer
            }
            if item.tags.contains("mediaProject") || item.tags.contains("modelImage") {
                let isModel = item.tags.contains("modelImage")
                return SpaceEntryVerdict(
                    entryID: item.entryID,
                    verdict: .review,
                    whatIsIt: isModel ? "大体积模型或镜像文件" : "媒体或工程文件",
                    impact: isModel ? "删后需要重新下载或训练模型权重。" : "可能属于个人原创或项目素材，删后不可恢复。",
                    canRebuild: isModel,
                    category: isModel ? "模型权重" : "个人素材",
                    decisionHint: isModel
                        ? "如果对应本地工具/项目已不再使用可删；否则保留。"
                        : "如果已成片备份且不再返工剪辑可删；否则保留。",
                    isOfflineHeuristic: true
                )
            }
            let what = item.kind == "dir" ? "普通目录（含 \(item.itemCount) 项）" : "普通文件"
            return SpaceEntryVerdict(
                entryID: item.entryID,
                verdict: .review,
                whatIsIt: what,
                impact: "离线规则无法识别具体业务用途。",
                canRebuild: false,
                category: item.kind == "dir" ? "待确认目录" : "待确认文件",
                decisionHint: "如果近期不再需要访问该路径可先移入废纸篓；否则保留。",
                isOfflineHeuristic: true
            )
        }
    }

    /// 解析模型返回的 JSON，并强制执行本地确定性硬护栏（受保护/排除/云端/未知 ID）。
    static func parseAndGuard(
        rawText: String,
        packet: SpaceAnalysisPacket
    ) throws -> [SpaceEntryVerdict] {
        let jsonText = extractJSONObject(from: rawText)
        guard let data = jsonText.data(using: .utf8),
            let envelope = try? JSONDecoder().decode(LLMSpaceEnvelope.self, from: data)
        else {
            throw RemoteAdvisorGateway.GatewayError.invalidResponse("模型未返回有效的空间判别 JSON。")
        }

        let inputByID = Dictionary(
            packet.items.map { ($0.entryID, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        var resolvedByID: [UInt32: SpaceEntryVerdict] = [:]
        for raw in envelope.verdicts {
            guard let item = inputByID[raw.entryID] else { continue }
            if let locked = localGuardVerdict(for: item, excludedPaths: packet.excludedPaths, offline: false) {
                resolvedByID[item.entryID] = locked
                continue
            }
            let kind = SpaceVerdictKind(rawValue: raw.verdict.lowercased()) ?? .review
            let what = raw.whatIsIt.trimmingCharacters(in: .whitespacesAndNewlines)
            let impact = raw.impact.trimmingCharacters(in: .whitespacesAndNewlines)
            let category = raw.category?.trimmingCharacters(in: .whitespacesAndNewlines)
            let hint = raw.decisionHint?.trimmingCharacters(in: .whitespacesAndNewlines)
            let normalizedCategory = (category?.isEmpty == false) ? category : defaultCategory(for: kind, item: item)
            resolvedByID[item.entryID] = SpaceEntryVerdict(
                entryID: item.entryID,
                verdict: kind,
                whatIsIt: what.isEmpty ? (item.kind == "dir" ? "目录" : "文件") : what,
                impact: impact.isEmpty ? "请结合目录位置确认后再决定是否移入废纸篓。" : impact,
                canRebuild: raw.canRebuild ?? (kind == .delete),
                category: normalizedCategory,
                decisionHint: (hint?.isEmpty == false) ? hint : nil,
                guardedByLocalRule: false,
                guardReason: nil,
                isOfflineHeuristic: false
            )
        }

        // 确保被本地硬护栏保护的输入条目即便模型漏回也具备保护标签。
        for item in packet.items where resolvedByID[item.entryID] == nil {
            if let locked = localGuardVerdict(for: item, excludedPaths: packet.excludedPaths, offline: false) {
                resolvedByID[item.entryID] = locked
            }
        }

        return packet.items.compactMap { resolvedByID[$0.entryID] }
    }

    private static func supersededSiblingVerdict(
        for item: SpaceAnalysisItemInput,
        offline: Bool
    ) -> SpaceEntryVerdict? {
        guard let note = item.siblingNote, note.contains("非最新") else { return nil }
        return SpaceEntryVerdict(
            entryID: item.entryID,
            verdict: .delete,
            whatIsIt: "同系列中的旧版本",
            impact: note,
            canRebuild: true,
            category: "旧版本",
            isOfflineHeuristic: offline
        )
    }

    private static func installerVerdict(
        for item: SpaceAnalysisItemInput,
        installedAppNames: [String],
        offline: Bool
    ) -> SpaceEntryVerdict? {
        let lower = item.displayPath.lowercased()
        let isInstaller =
            item.tags.contains("installerArchive")
            || installerExtensions.contains { lower.hasSuffix($0) }
        guard isInstaller else { return nil }

        let filename = ((item.displayPath as NSString).lastPathComponent as NSString).deletingPathExtension
            .lowercased()
        let matchedApp = installedAppNames.first { app in
            let appKey = app.lowercased().replacingOccurrences(of: " ", with: "")
            let fileKey = filename.replacingOccurrences(of: " ", with: "")
            return appKey.count >= 3 && (fileKey.hasPrefix(appKey) || fileKey.contains(appKey))
        }
        if let matchedApp {
            return SpaceEntryVerdict(
                entryID: item.entryID,
                verdict: .delete,
                whatIsIt: "\(matchedApp) 安装包（已安装）",
                impact: "本机已检测到应用「\(matchedApp)」，安装包可安全移入废纸篓。",
                canRebuild: true,
                category: "旧安装包",
                isOfflineHeuristic: offline
            )
        }
        if (item.modifiedDaysAgo ?? 0) >= staleInstallerDays {
            return SpaceEntryVerdict(
                entryID: item.entryID,
                verdict: .delete,
                whatIsIt: "早期下载的安装包或归档",
                impact: "修改超过 \(staleInstallerDays) 天，软件若已装好可安全移入废纸篓。",
                canRebuild: true,
                category: "旧安装包",
                isOfflineHeuristic: offline
            )
        }
        return nil
    }

    private static func isCacheOrUpdaterPath(_ displayPath: String) -> Bool {
        let lower = displayPath.lowercased()
        return cachePathMarkers.contains { lower.contains($0.lowercased()) }
    }

    private static func defaultCategory(for verdict: SpaceVerdictKind, item: SpaceAnalysisItemInput) -> String? {
        guard verdict == .delete else { return nil }
        if isCacheOrUpdaterPath(item.displayPath) { return "缓存与更新包" }
        if item.tags.contains("buildArtifact") { return "构建产物" }
        if item.tags.contains("installerArchive") { return "旧安装包" }
        return "可清理项"
    }

    /// 本地硬护栏：命中系统保护、全局排除或 iCloud 云端占位时无条件锁定为 `keep`。
    private static func localGuardVerdict(
        for item: SpaceAnalysisItemInput,
        excludedPaths: [String],
        offline: Bool
    ) -> SpaceEntryVerdict? {
        if item.isProtected {
            let reason = item.protectedReason ?? "受系统保护，不可直接移入废纸篓"
            return SpaceEntryVerdict(
                entryID: item.entryID,
                verdict: .keep,
                whatIsIt: "受保护的系统或关键目录",
                impact: reason,
                canRebuild: false,
                guardedByLocalRule: true,
                guardReason: "受系统保护",
                isOfflineHeuristic: offline
            )
        }
        if isExcluded(path: item.displayPath, excludedPaths: excludedPaths) {
            return SpaceEntryVerdict(
                entryID: item.entryID,
                verdict: .keep,
                whatIsIt: "已加入全局排除列表的项目",
                impact: "已按你的排除规则锁定保留，不会纳入清理建议。",
                canRebuild: false,
                guardedByLocalRule: true,
                guardReason: "命中排除列表",
                isOfflineHeuristic: offline
            )
        }
        if item.tags.contains("dataless") {
            return SpaceEntryVerdict(
                entryID: item.entryID,
                verdict: .keep,
                whatIsIt: "仅存于 iCloud 云端的占位文件",
                impact: "本地不占物理空间，删除会同步移除云端副本，建议保留。",
                canRebuild: false,
                guardedByLocalRule: true,
                guardReason: "仅存云端",
                isOfflineHeuristic: offline
            )
        }
        return nil
    }

    private static func isExcluded(path: String, excludedPaths: [String]) -> Bool {
        excludedPaths.contains { excluded in
            !excluded.isEmpty && (path == excluded || path.hasPrefix(excluded + "/"))
        }
    }

    private static func extractJSONObject(from text: String) -> String {
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}") else {
            return text
        }
        return String(text[start...end])
    }
}

private struct LLMSpaceEnvelope: Decodable {
    struct Item: Decodable {
        let entryID: UInt32
        let verdict: String
        let category: String?
        let whatIsIt: String
        let impact: String
        let decisionHint: String?
        let canRebuild: Bool?

        enum CodingKeys: String, CodingKey {
            case entryID = "entry_id"
            case verdict
            case category
            case whatIsIt = "what_is_it"
            case impact
            case decisionHint = "decision_hint"
            case canRebuild = "can_rebuild"
        }
    }

    let verdicts: [Item]
}
