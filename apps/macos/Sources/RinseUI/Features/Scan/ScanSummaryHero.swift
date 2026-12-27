import RinseContract
import SwiftUI

/// 扫描结果页紧凑摘要头：左侧「主数字 + 单位 + 眉题」自然成句、次级遥测紧随其下，
/// 右侧只留重扫操作，收束于 8pt 分段构成条。
struct ScanSummaryHero: View {
    @Environment(\.colorSchemeContrast) private var contrast

    let plan: Plan
    let segments: [ScanDomainSummary]
    let selectedCategory: ScanResultCategory?
    let isShowingStaleFromFailure: Bool
    /// 当前范围内已勾选待清理的条目数与体积；为 0 时主按钮禁用。
    let pendingCount: Int
    let pendingBytes: UInt64
    /// 是否所有 `Safe` 项都已按默认勾选（决定按钮文案是「一键清理」还是「清理已选」）。
    let isDefaultSelection: Bool
    /// 清理进行中：主按钮换成进度态并禁用重扫。
    let isCleaning: Bool
    /// 智能顾问分析进行中：顾问按钮切换为进度态，再次点击可取消。
    var isAnalyzingAdvisor = false
    /// 是否已配置模型供应商（仅用于悬停提示说明）。
    var hasConfiguredAdvisor = false
    let onSelectCategory: (ScanResultCategory) -> Void
    let onRescan: () -> Void
    var onAdvisorAction: (() -> Void)? = nil
    let onClean: () -> Void

    var body: some View {
        let parts = DisplayFormat.byteParts(plan.reclaimableBytes)

        VStack(alignment: .leading, spacing: Theme.spacing12) {
            HStack(alignment: .center, spacing: Theme.spacing16) {
                headlineCluster(parts: parts)

                Spacer(minLength: Theme.spacing16)

                actionCluster
            }
            .help(plan.resultsSummaryHelp)

            if !segments.isEmpty {
                ScanCompositionBar(
                    segments: segments,
                    selectedCategory: selectedCategory,
                    onSelect: onSelectCategory
                )
            }
        }
    }

    /// 左对齐双行：第一行是一句读得通的「体积 + 对象」，第二行归位遍历遥测。
    ///
    /// 两行间距只有 ``Theme/spacing4``——它们是同一组读数；与下方构成条之间才用 ``Theme/spacing12``。
    private func headlineCluster(parts: (value: String, unit: String)) -> some View {
        VStack(alignment: .leading, spacing: Theme.spacing4) {
            headlineSentence(parts: parts)

            Text(plan.resultsMetaCaption)
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textTertiary(for: contrast))
                .monospacedDigit()
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilitySummary(parts: parts))
    }

    /// 单基线读数：`67.5 GB  可释放 · 建议清理 91 / 206 项`。
    ///
    /// 三层光学间距逐段显式给出，读起来才不是一串贴死的字：
    /// 数值与单位 ``Theme/spacing6``（同一数值的两半，略松但不断开）、
    /// 数值组与说明组 ``Theme/spacing12``（换了一层意思，需要明显停顿）、
    /// 眉题与数量口径两侧各 ``Theme/spacing4``（中点 `·` 恰好居中）。
    private func headlineSentence(parts: (value: String, unit: String)) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(parts.value)
                .font(Theme.fontScanHero)
                .foregroundStyle(Theme.textPrimary)
                .monospacedDigit()
                // 抵消大数字字形框左侧自带留白，使其外缘与下方遥测、构成条、图例圆点同轴。
                .padding(.leading, -Theme.spacing2)

            Text(parts.unit)
                .font(Theme.fontTitle)
                .foregroundStyle(Theme.textTertiary(for: contrast))
                .padding(.leading, Theme.spacing6)

            descriptionGroup
                .padding(.leading, Theme.spacing12)
        }
    }

    /// 眉题 + 数量口径（+ 上次结果微徽章）：三者在同一基线连读，中点两侧等距。
    private var descriptionGroup: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.spacing4) {
            Text(plan.resultsHeroTitle)
                .font(Theme.fontBodyMedium)
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)

            if let scopeBadge = plan.resultsScopeBadge {
                Text(Plan.resultsMetaSeparator)
                    .font(Theme.fontBody)
                    .foregroundStyle(Theme.textTertiary(for: contrast))

                Text(scopeBadge)
                    .font(Theme.fontBody)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                    .monospacedDigit()
                    .lineLimit(1)
            }

            if isShowingStaleFromFailure {
                Text("上次扫描结果")
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.caution)
                    .padding(.horizontal, Theme.spacing6)
                    .padding(.vertical, Theme.spacing2)
                    .background(Theme.caution.opacity(Theme.tintFillOpacity))
                    .clipShape(RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous))
                    .fixedSize()
            }
        }
    }

    /// 右侧操作区：按「轻 → 中 → 重」递进（重扫 → 智能顾问 → 一键清理），主按钮稳落最右。
    private var actionCluster: some View {
        HStack(spacing: Theme.spacing8) {
            Button(action: onRescan) {
                HStack(spacing: Theme.spacing4) {
                    Image(systemName: "arrow.clockwise")
                        .font(Theme.fontMicro)
                    Text("重新扫描")
                }
            }
            .buttonStyle(ScanGhostPillButtonStyle())
            .disabled(isCleaning)
            .help("重新扫描 (⌘R)")
            .accessibilityLabel("重新扫描")

            if let onAdvisorAction {
                advisorButton(action: onAdvisorAction)
            }

            cleanButton
        }
    }

    private func advisorButton(action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: Theme.spacing4) {
                if isAnalyzingAdvisor {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(Theme.accent)
                } else {
                    Image(systemName: "sparkles")
                        .font(Theme.fontMicro)
                }
                Text(isAnalyzingAdvisor ? "分析中…" : "智能顾问")
            }
        }
        .buttonStyle(ScanAdvisorPillButtonStyle())
        .disabled(isCleaning)
        .help(
            isAnalyzingAdvisor
                ? "点击取消本次智能顾问分析"
                : (hasConfiguredAdvisor
                    ? "分析每项缓存的删除影响并生成清理策略"
                    : "分析每项缓存的删除影响与清理方案（需先配置模型）")
        )
        .accessibilityLabel(isAnalyzingAdvisor ? "取消智能顾问分析" : "智能顾问")
    }

    private static let cleanButtonMinWidth: CGFloat = 164

    private var cleanButton: some View {
        Button(action: onClean) {
            HStack(spacing: Theme.spacing6) {
                if isCleaning {
                    ProgressView()
                        .controlSize(.small)
                        .tint(Theme.onAccent)
                } else {
                    Image(systemName: "trash")
                        .font(Theme.fontMicro)
                }
                Text(cleanTitle)
                    .monospacedDigit()
            }
            .frame(minWidth: Self.cleanButtonMinWidth)
        }
        .buttonStyle(PrimaryButtonStyle())
        .disabled(pendingCount == 0 || isCleaning)
        .help(cleanHelp)
        .accessibilityLabel(cleanTitle)
    }

    /// 按钮文案跟着「范围 + 勾选状态」走：自定义勾选时直接显示本次释放体积，联动更直观。
    private var cleanTitle: String {
        if isCleaning { return "清理中…" }
        guard pendingCount > 0 else { return "一键清理" }
        let sizeText = DisplayFormat.byteCount(pendingBytes)
        if let scopeName = selectedCategory?.shortLabel {
            return "清理\(scopeName) · \(sizeText)"
        }
        return isDefaultSelection ? "一键清理" : "清理 \(sizeText)"
    }

    private var cleanHelp: String {
        if isCleaning { return "正在把文件移入废纸篓" }
        guard pendingCount > 0 else {
            return "当前范围没有勾选可清理的项目；勾选列表左侧的复选框后再试"
        }
        let countText = DisplayFormat.groupedCount(UInt64(pendingCount))
        return "将 \(countText) 项（\(DisplayFormat.byteCount(pendingBytes))）移入废纸篓。"
            + "按下后会先列出每一类是什么、删了会怎样，再确认。完成后可撤销。"
    }

    /// 双行摘要合成一句话念给 VoiceOver：先体积，再遍历口径。
    private func accessibilitySummary(parts: (value: String, unit: String)) -> String {
        var summary = "\(plan.resultsHeroTitle) \(parts.value) \(parts.unit)"
        if let scopeBadge = plan.resultsScopeBadge {
            summary += "，\(scopeBadge)"
        }
        summary += "，\(plan.resultsMetaCaption)"
        guard isShowingStaleFromFailure else { return summary }
        return "\(summary)，上次扫描结果"
    }
}

/// 轻级胶囊按钮：透明底 + 细描边，用于「重新扫描」等低频辅助操作。
private struct ScanGhostPillButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        let isActive = isHovered && isEnabled
        configuration.label
            .font(Theme.fontCaption)
            .foregroundStyle(isActive ? Theme.textPrimary : Theme.textSecondary)
            .padding(.horizontal, Theme.spacing12)
            .frame(minHeight: Theme.buttonHeight, maxHeight: Theme.buttonHeight)
            .background(isActive ? Theme.surface.opacity(0.75) : Color.clear, in: Capsule())
            .overlay {
                Capsule()
                    .strokeBorder(
                        Theme.cardBorder(for: contrast, isHovered: isActive),
                        lineWidth: Theme.hairlineWidth
                    )
            }
            .contentShape(Capsule())
            .opacity(isEnabled ? (configuration.isPressed ? Theme.pressedOpacity : 1) : Theme.disabledOpacity)
            .animation(reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration), value: isHovered)
            .onReliableHover { isHovered = $0 }
    }
}

/// 中级浅青胶囊按钮：与主按钮同高 32pt，浅青底 + 强调细边，用于「智能顾问」。
private struct ScanAdvisorPillButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        let isActive = isHovered && isEnabled
        configuration.label
            .font(Theme.fontCaption)
            .foregroundStyle(Theme.accent)
            .padding(.horizontal, Theme.spacing12)
            .frame(minHeight: Theme.buttonHeight, maxHeight: Theme.buttonHeight)
            .background(Theme.accentSubtle, in: Capsule())
            .overlay {
                Capsule()
                    .strokeBorder(
                        Theme.accent.opacity(
                            isActive || contrast == .increased
                                ? Theme.tintBorderOpacity
                                : Theme.tintFillOpacity
                        ),
                        lineWidth: Theme.hairlineWidth
                    )
            }
            .contentShape(Capsule())
            .scaleEffect(configuration.isPressed && isEnabled && !reduceMotion ? Theme.buttonPressedScale : 1)
            .opacity(isEnabled ? (configuration.isPressed ? Theme.pressedOpacity : 1) : Theme.disabledOpacity)
            .animation(reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration), value: isHovered)
            .onReliableHover { isHovered = $0 }
    }
}
