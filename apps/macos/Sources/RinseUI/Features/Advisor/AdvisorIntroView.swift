import RinseContract
import SwiftUI

/// 顾问初始入口态：开放式页头 + 主角级双层白瓷提问盒 + 2×4 场景浮卡 + 底部安全铭牌。
///
/// 彻底剥离空间页的大数字借壳与右上角重复按钮，将「输入问题 → 选择引擎 → 预览脱敏摘要 → 开始诊断」
/// 收束进唯一的核心白瓷提问盒，让视觉重心与操作动线浑然一体。
struct AdvisorIntroView: View {
    private static let headerTitleFont = Font.system(size: 22, weight: .semibold)
    private static let composerInputFont = Font.system(size: 14, weight: .regular)
    private static let composerToolbarPaddingV: CGFloat = 10

    let model: AppModel
    @Bindable var advisor: AdvisorViewModel
    let onOpenProviders: () -> Void
    let onPreviewPayload: () -> Void

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var isQueryFocused: Bool
    @State private var isComposerHovered = false
    @State private var isEngineHovered = false
    @State private var hoveredScenarioID: String?

    private var symptomScenarios: [AdvisorScenario] {
        AdvisorViewModel.defaultScenarios.filter { $0.group == .symptom }
    }

    private var specialtyScenarios: [AdvisorScenario] {
        AdvisorViewModel.defaultScenarios.filter { $0.group == .specialty }
    }

    private var isRemoteFailed: Bool {
        if case .failed = advisor.phase, advisor.config.activeProvider != nil {
            return true
        }
        return false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: Theme.cardGap) {
                openHeader
                composerCard
                scenarioGrid
            }
            Spacer(minLength: Theme.cardGap)
            AdvisorSafetyFooter()
        }
    }

    // MARK: 上段 · 顾问专属开放式页头

    private var openHeader: some View {
        VStack(alignment: .leading, spacing: Theme.spacing4) {
            Text("智能顾问")
                .font(Self.headerTitleFont)
                .foregroundStyle(Theme.textPrimary)
            AdvisorContextSummaryLine(model: model)
        }
        .padding(.top, Theme.spacing4)
    }

    // MARK: 主角 · 双层白瓷智能提问盒

    private var composerCard: some View {
        let borderColor: Color =
            if isQueryFocused {
                Theme.focusRing
            } else {
                Theme.cardBorder(for: contrast, isHovered: isComposerHovered)
            }
        let shadowColor = isComposerHovered || isQueryFocused ? Theme.cardShadowHover : Theme.cardShadow

        return VStack(spacing: 0) {
            composerInputRow
            Hairline()
                .padding(.horizontal, Theme.spacing16)
            composerToolbar
        }
        .background(
            Theme.surface,
            in: RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous)
                .strokeBorder(borderColor, lineWidth: Theme.hairlineWidth)
        }
        .shadow(
            color: shadowColor,
            radius: Theme.cardShadowRadius,
            x: 0,
            y: Theme.cardShadowY
        )
        .animation(
            reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration),
            value: isQueryFocused
        )
        .animation(
            reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration),
            value: isComposerHovered
        )
        .onReliableHover { isComposerHovered = $0 }
    }

    private var composerInputRow: some View {
        HStack(spacing: Theme.spacing12) {
            TextField(
                "描述你的 Mac 症状或问题，例如「为什么最近磁盘掉得很快」…",
                text: $advisor.queryText
            )
            .textFieldStyle(.plain)
            .font(Self.composerInputFont)
            .foregroundStyle(Theme.textPrimary)
            .focused($isQueryFocused)
            .onSubmit {
                advisor.startDiagnosis(model: model)
            }

            if !advisor.queryText.isEmpty {
                Button {
                    advisor.queryText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(Theme.fontBody)
                        .foregroundStyle(Theme.textTertiary(for: contrast))
                }
                .buttonStyle(.plain)
                .help("清空输入")
                .accessibilityLabel("清空输入")
            }
        }
        .padding(.horizontal, Theme.spacing20)
        .padding(.top, Theme.spacing16)
        .padding(.bottom, Theme.spacing12)
    }

    private var composerToolbar: some View {
        HStack(spacing: Theme.spacing8) {
            engineSelectorMenu
            payloadPreviewButton
            Spacer(minLength: Theme.spacing12)
            if isRemoteFailed {
                Button("改用离线规则") {
                    advisor.selectActiveProvider(AdvisorConfig.offlineProviderID)
                    advisor.startDiagnosis(model: model)
                }
                .buttonStyle(TextButtonStyle(tint: Theme.accent))
            }
            Button("开始诊断") {
                advisor.startDiagnosis(model: model)
            }
            .buttonStyle(PrimaryButtonStyle())
        }
        .padding(.horizontal, Theme.spacing16)
        .padding(.vertical, Self.composerToolbarPaddingV)
    }

    private var engineSelectorMenu: some View {
        let isOffline = advisor.config.activeProvider == nil
        let capsuleFill = isOffline ? Theme.surfaceSubtle : Theme.accentSubtle
        let capsuleBorder =
            isOffline
            ? Theme.cardBorder(for: contrast, isHovered: isEngineHovered)
            : Theme.accent.opacity(isEngineHovered ? Theme.tintBorderOpacity : Theme.tintFillOpacity)

        return Menu {
            Button {
                advisor.selectActiveProvider(AdvisorConfig.offlineProviderID)
            } label: {
                if advisor.config.activeProviderID == AdvisorConfig.offlineProviderID {
                    Label("仅离线规则（默认）", systemImage: "checkmark")
                } else {
                    Text("仅离线规则（默认）")
                }
            }
            if !advisor.config.providers.isEmpty {
                Divider()
                ForEach(advisor.config.providers) { provider in
                    Button {
                        advisor.selectActiveProvider(provider.id)
                    } label: {
                        let title =
                            provider.modelID.isEmpty
                            ? provider.displayName
                            : "\(provider.displayName) · \(provider.modelID)"
                        if advisor.config.activeProviderID == provider.id {
                            Label(title, systemImage: "checkmark")
                        } else {
                            Text(title)
                        }
                    }
                }
            }
            Divider()
            Button("管理模型与供应商…", action: onOpenProviders)
            Button("添加自定义供应商…") {
                advisor.openProvidersManager(creatingNew: true)
            }
        } label: {
            HStack(spacing: Theme.spacing6) {
                StatusDot(
                    color: isOffline ? Theme.textTertiary(for: contrast) : Theme.accent,
                    diameter: Theme.spaceLegendDot
                )
                Text(advisor.config.activeEngineLabel)
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
            }
            .padding(.horizontal, Theme.spacing12)
            .frame(height: Theme.buttonHeight)
            .background(capsuleFill, in: Capsule())
            .overlay {
                Capsule()
                    .strokeBorder(capsuleBorder, lineWidth: Theme.hairlineWidth)
            }
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .onReliableHover { isEngineHovered = $0 }
    }

    private var payloadPreviewButton: some View {
        Button(action: onPreviewPayload) {
            HStack(spacing: Theme.spacing4) {
                Image(systemName: "lock.shield")
                    .font(Theme.fontInlineIcon)
                Text("脱敏摘要")
            }
        }
        .buttonStyle(TextButtonStyle())
        .help("预览即将用于诊断的脱敏系统摘要")
    }

    // MARK: 中段 · 2 列白瓷浮卡（方案 A 无行间分割线）

    private var scenarioGrid: some View {
        HStack(alignment: .top, spacing: Theme.cardGap) {
            AdvisorScenarioCard(
                title: "按症状诊断",
                scenarios: symptomScenarios,
                hoveredScenarioID: hoveredScenarioID,
                onHoverChanged: updateHover,
                onSelect: handleScenario
            )
            .frame(maxWidth: .infinity)

            AdvisorScenarioCard(
                title: "专项决策与整理",
                scenarios: specialtyScenarios,
                hoveredScenarioID: hoveredScenarioID,
                onHoverChanged: updateHover,
                onSelect: handleScenario
            )
            .frame(maxWidth: .infinity)
        }
        .fixedSize(horizontal: false, vertical: true)
        .onReliableHover { inside in
            if !inside { hoveredScenarioID = nil }
        }
    }

    private func updateHover(id: String, hovering: Bool) {
        if hovering {
            hoveredScenarioID = id
        } else if hoveredScenarioID == id {
            hoveredScenarioID = nil
        }
    }

    private func handleScenario(_ scenario: AdvisorScenario) {
        advisor.queryText = scenario.title
        advisor.startDiagnosis(query: scenario.prompt, model: model)
    }
}

private struct AdvisorScenarioCard: View {
    let title: String
    let scenarios: [AdvisorScenario]
    let hoveredScenarioID: String?
    let onHoverChanged: (String, Bool) -> Void
    let onSelect: (AdvisorScenario) -> Void

    var body: some View {
        GroupedListCard(title: title) {
            ForEach(scenarios) { scenario in
                AdvisorScenarioRow(
                    scenario: scenario,
                    isHovered: hoveredScenarioID == scenario.id,
                    onHoverChanged: { onHoverChanged(scenario.id, $0) },
                    action: { onSelect(scenario) }
                )
            }
        }
    }
}

private struct AdvisorScenarioRow: View {
    let scenario: AdvisorScenario
    let isHovered: Bool
    let onHoverChanged: (Bool) -> Void
    let action: () -> Void

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.spacing12) {
                IconBadge(
                    systemName: scenario.symbol,
                    font: Theme.fontBodyMedium,
                    foreground: isHovered ? Theme.accent : Theme.textSecondary,
                    background: isHovered ? Theme.accentSubtle : Theme.surfaceRaised,
                    size: Theme.spaceQuickIconSize
                )

                Text(scenario.title)
                    .font(Theme.fontBodyMedium)
                    .foregroundStyle(Theme.textPrimary)

                Spacer(minLength: Theme.spacing8)

                Text(scenario.detail)
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textTertiary(for: contrast))

                Image(systemName: "chevron.right")
                    .font(Theme.fontMicro)
                    .foregroundStyle(
                        isHovered || contrast == .increased
                            ? Theme.textSecondary
                            : Theme.tick
                    )
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, Theme.spacing8)
            .padding(.vertical, Theme.spacing8)
            .contentShape(Rectangle())
            .listRowBackground(isHovered: isHovered)
        }
        .buttonStyle(.plain)
        .onReliableHover(perform: onHoverChanged)
    }
}

/// 顾问页底部安全铭牌，与 `SpaceSafetyFooter` 保持视觉同源。
struct AdvisorSafetyFooter: View {
    var body: some View {
        SafetyFooter(leadingCaption: "仅发送脱敏摘要 · 移入废纸篓可撤销")
    }
}

/// 独立订阅系统读数（含 1 Hz 内存压力）的副标题行，隔离顾问首页输入区免受每秒重绘。
private struct AdvisorContextSummaryLine: View {
    let model: AppModel

    var body: some View {
        Text(summaryText)
            .font(Theme.fontCaption)
            .monospacedDigit()
            .foregroundStyle(Theme.textSecondary)
    }

    private var summaryText: String {
        var segments: [String] = []
        if let plan = model.lastScan?.plan, !plan.findings.isEmpty {
            let size = DisplayFormat.byteCount(plan.reclaimableBytes)
            segments.append("最近扫描待决策 \(plan.findings.count) 项（\(size)）")
        } else if let disk = model.disk {
            segments.append("磁盘可用 \(DisplayFormat.byteCount(disk.importantAvailableBytes))")
            if disk.purgeableBytes > 0 {
                segments.append("可清除 \(DisplayFormat.byteCount(disk.purgeableBytes))")
            }
        }
        if let memory = model.memory {
            segments.append("内存压力\(memory.pressure.label)")
        }
        if segments.isEmpty {
            return "基于本机脱敏快照，提供空间归因、性能排查与安全清理决策"
        }
        return segments.joined(separator: " · ")
    }
}
