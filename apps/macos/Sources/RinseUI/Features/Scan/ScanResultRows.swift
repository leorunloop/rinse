import AppKit
import RinseContract
import SwiftUI

/// 扫描结果列表里的发现行：体积占比微光底、路径、可选过滤徽章、归属、静默风险、体积、变动时间与 Finder 按钮。
struct ScanFindingRow: View {
    static let columnSpacing: CGFloat = 10
    static let rowPaddingH: CGFloat = Theme.spacing20
    static let categoryWidth: CGFloat = 54
    static let sizeWidth: CGFloat = 70
    static let ageWidth: CGFloat = 62
    static let revealWidth: CGFloat = 24
    static let rowHeight: CGFloat = 41
    static let minWashFraction = 0.02

    private static let statusDotDiameter: CGFloat = 6
    private static let dotLeadingInset: CGFloat = Theme.spacing8
    private static let ringLineWidth: CGFloat = 1.3
    private static let tagPaddingH: CGFloat = 6
    private static let tagPaddingV: CGFloat = 2

    @Environment(\.colorSchemeContrast) private var contrast

    let finding: Finding
    let home: String
    let category: ScanResultCategory
    let showsCategoryTag: Bool
    let showsSelectionDot: Bool
    let relativeShare: Double
    let isSelected: Bool
    /// 是否显示行首复选框（只有可清理的视角才给）。
    var showsCheckbox = false
    /// 复选框是否勾选。
    var isChecked = false
    /// 这一条是否已移入废纸篓：置灰、禁用勾选与 Finder。
    var isCleaned = false
    var onToggleCheck: (() -> Void)? = nil
    /// 把当前路径加入全局排除列表（不再扫描）。
    var onExclude: (() -> Void)? = nil
    var skipReason: String? = nil
    /// 智能顾问生成的单行副标题（例如「Chrome 网页缓存 · 删后短期重下」）。
    var advisorSubtitle: String? = nil
    /// 相较上次扫描的显著增量标记（如 `+1.8 GB` 或 `新增`）。
    var deltaBadge: String? = nil
    /// 三栏展开时可临时隐藏「变动」列，为路径名与副标题留足横向空间。
    var showsAgeColumn = true
    /// 当前行是否正在右侧检视栏中查看详情。
    var isInspected = false
    /// 点击行主体查看单项详情建议。
    var onInspect: (() -> Void)? = nil
    var showsHairline = true

    var body: some View {
        let relativePath = DisplayFormat.shortPath(finding.path, home: home)

        HStack(spacing: Self.columnSpacing) {
            if showsCheckbox {
                ScanRowCheckbox(
                    isChecked: isChecked,
                    isDisabled: isCleaned,
                    isSelectedHint: isSelected,
                    action: { onToggleCheck?() }
                )
            }

            VStack(alignment: .leading, spacing: Theme.spacing2) {
                HStack(spacing: Theme.spacing6) {
                    Text(relativePath)
                        .font(Theme.fontBody)
                        .foregroundStyle(isCleaned ? Theme.textTertiary(for: contrast) : Theme.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(rowHelp)

                    if let deltaBadge, !isCleaned {
                        Text(deltaBadge)
                            .font(Theme.fontMicro)
                            .foregroundStyle(Theme.caution)
                            .monospacedDigit()
                            .padding(.horizontal, Self.tagPaddingH)
                            .padding(.vertical, 1)
                            .background(Theme.caution.opacity(Theme.tintFillOpacity))
                            .clipShape(RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous))
                            .fixedSize()
                            .help("较上次扫描显著增长")
                    }

                }

                if let advisorSubtitle, !advisorSubtitle.isEmpty {
                    Text(advisorSubtitle)
                        .font(Theme.fontMicro)
                        .foregroundStyle(Theme.textTertiary(for: contrast))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }

            if isCleaned {
                Text("已移入废纸篓")
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                    .padding(.horizontal, Self.tagPaddingH)
                    .padding(.vertical, Self.tagPaddingV)
                    .background(Theme.surfaceRaised.opacity(ScanStageMetrics.filteredTagFillOpacity))
                    .clipShape(RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous))
                    .fixedSize()
            }

            if showsSelectionDot, !isSelected, !isCleaned {
                Text("已过滤")
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                    .padding(.horizontal, Self.tagPaddingH)
                    .padding(.vertical, Self.tagPaddingV)
                    .background(Theme.surfaceRaised.opacity(ScanStageMetrics.filteredTagFillOpacity))
                    .clipShape(RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous))
                    .fixedSize()
                    .help(skipReason ?? "未纳入建议清理")
            }

            Spacer(minLength: Theme.spacing6)

            if showsCategoryTag {
                Text(category.shortLabel)
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                    .lineLimit(1)
                    .frame(width: Self.categoryWidth, alignment: .trailing)
                    .help("\(category.impactSummary)：\(category.impactDetail)")
            }

            RiskChip(risk: finding.risk)

            Text(DisplayFormat.byteCount(finding.bytes))
                .font(Theme.fontTableNumber)
                .foregroundStyle(isCleaned ? Theme.textTertiary(for: contrast) : Theme.textPrimary)
                .lineLimit(1)
                .frame(width: Self.sizeWidth, alignment: .trailing)

            if showsAgeColumn {
                Text(DisplayFormat.age(days: finding.ageDays))
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                    .monospacedDigit()
                    .lineLimit(1)
                    .frame(width: Self.ageWidth, alignment: .trailing)
            }

            if isCleaned {
                // 已移出：Finder 按钮不再有意义，占位保持列宽不跳。
                Color.clear
                    .frame(width: ScanFindingRow.revealWidth, height: ScanFindingRow.revealWidth)
            } else {
                FinderRevealButton(path: finding.path, relativeLabel: relativePath)
            }
        }
        .padding(.horizontal, Self.rowPaddingH)
        .padding(.vertical, advisorSubtitle?.isEmpty == false ? Theme.spacing6 : 0)
        .frame(minHeight: Self.rowHeight)
        .overlay(alignment: .leading) {
            if showsSelectionDot {
                selectionIndicator
                    .padding(.leading, Self.dotLeadingInset)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            onInspect?()
        }
        .background {
            ZStack {
                ScanRowBackdrop(bytes: finding.bytes, relativeShare: relativeShare)
                if isInspected {
                    Theme.railSelectedFill.opacity(0.75)
                }
            }
        }
        .overlay(alignment: .leading) {
            if isInspected {
                Rectangle()
                    .fill(Theme.accent)
                    .frame(width: 2.5)
            }
        }
        .overlay(alignment: .bottom) {
            if showsHairline {
                Hairline(color: Theme.borderSubtle)
            }
        }
        .contextMenu {
            if let onExclude {
                Button("不再扫描此项", action: onExclude)
            }
        }
    }

    /// 悬停说明：把「这是什么、删了会怎样」直接给到用户，而不是只给一个路径。
    private var rowHelp: String {
        var lines = [finding.path, "\(category.impactSummary)：\(category.impactDetail)"]
        if let caveat = category.developerCaveat {
            lines.append(caveat)
        }
        return lines.joined(separator: "\n\n")
    }

    @ViewBuilder
    private var selectionIndicator: some View {
        if isSelected {
            StatusDot(color: Theme.accent, diameter: Self.statusDotDiameter)
                .help("已纳入建议清理")
        } else {
            Circle()
                .strokeBorder(Theme.border(for: contrast), lineWidth: Self.ringLineWidth)
                .frame(width: Self.statusDotDiameter, height: Self.statusDotDiameter)
                .help(skipReason ?? "未纳入建议清理")
        }
    }
}

/// 扫描结果列表里的已过滤行：优先展示路径、所属域、简化过滤原因、体积与 Finder 按钮。
struct ScanSkippedRow: View {
    static let reasonWidth: CGFloat = 176
    private static let indexWidth: CGFloat = 38

    @Environment(\.colorSchemeContrast) private var contrast

    let index: Int
    let item: SkippedFindingItem
    let home: String
    let showsCategoryTag: Bool
    let relativeShare: Double
    var showsHairline = true

    var body: some View {
        HStack(spacing: ScanFindingRow.columnSpacing) {
            if let path = item.path {
                let relativePath = DisplayFormat.shortPath(path, home: home)
                Text(relativePath)
                    .font(Theme.fontBody)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(path)

                Spacer(minLength: Theme.spacing6)

                if showsCategoryTag {
                    Text(item.category.shortLabel)
                        .font(Theme.fontMicro)
                        .foregroundStyle(Theme.textTertiary(for: contrast))
                        .lineLimit(1)
                        .frame(width: ScanFindingRow.categoryWidth, alignment: .trailing)
                }

                Text(item.reason)
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(width: Self.reasonWidth, alignment: .trailing)
                    .help(item.reason)

                Text(item.finding.map { DisplayFormat.byteCount($0.bytes) } ?? DisplayFormat.unavailable)
                    .font(Theme.fontTableNumber)
                    .foregroundStyle(item.finding == nil ? Theme.textTertiary(for: contrast) : Theme.textPrimary)
                    .lineLimit(1)
                    .frame(width: ScanFindingRow.sizeWidth, alignment: .trailing)

                FinderRevealButton(path: path, relativeLabel: relativePath)
            } else {
                Text("#\(index)")
                    .font(Theme.fontTableNumber)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                    .frame(width: Self.indexWidth, alignment: .trailing)

                Text(item.reason)
                    .font(Theme.fontBody)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(item.reason)

                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, ScanFindingRow.rowPaddingH)
        .frame(height: ScanFindingRow.rowHeight)
        .background {
            ScanRowBackdrop(bytes: item.bytes, relativeShare: relativeShare)
        }
        .overlay(alignment: .bottom) {
            if showsHairline {
                Hairline(color: Theme.borderSubtle)
            }
        }
    }
}

private struct ScanRowBackdrop: View {
    let bytes: UInt64
    let relativeShare: Double

    var body: some View {
        if bytes > 0 {
            let share = max(ScanFindingRow.minWashFraction, min(1, max(0, relativeShare)))
            Rectangle()
                .fill(Theme.accent.opacity(ScanStageMetrics.rowWashOpacity))
                .scaleEffect(x: CGFloat(share), y: 1, anchor: .leading)
                .allowsHitTesting(false)
        }
    }
}

private struct FinderRevealButton: View {
    let path: String
    let relativeLabel: String

    var body: some View {
        Button {
            FinderActions.reveal(path: path)
        } label: {
            Image(systemName: "folder")
                .font(Theme.fontInlineIcon)
                .foregroundStyle(Theme.textSecondary)
                .opacity(ScanStageMetrics.finderIconOpacity)
                .frame(width: ScanFindingRow.revealWidth, height: ScanFindingRow.revealWidth)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("在 Finder 中显示")
        .accessibilityLabel("在 Finder 中显示 \(relativeLabel)")
    }
}

/// 行首极简复选框：未勾选是空环，勾选是实心海盐青对勾。
///
/// 已移入废纸篓的行禁用它——同一条目不能清理两次。
struct ScanRowCheckbox: View {
    private static let boxSize: CGFloat = 14
    private static let ringWidth: CGFloat = 1.3

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let isChecked: Bool
    let isDisabled: Bool
    /// 这一条同时是「建议清理」里的入选项：未勾选时框线用强调色区分。
    let isSelectedHint: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                if isChecked {
                    RoundedRectangle(cornerRadius: Theme.radiusMicro, style: .continuous)
                        .fill(isDisabled ? Theme.textTertiary(for: contrast) : Theme.accent)

                    Image(systemName: "checkmark")
                        .font(Theme.fontCheckboxCheck)
                        .foregroundStyle(Theme.onAccent)
                } else {
                    RoundedRectangle(cornerRadius: Theme.radiusMicro, style: .continuous)
                        .strokeBorder(borderColor, lineWidth: Self.ringWidth)
                }
            }
            .frame(width: Self.boxSize, height: Self.boxSize)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? Theme.disabledOpacity : 1)
        .animation(reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration), value: isChecked)
        .accessibilityLabel(isChecked ? "取消勾选" : "勾选以清理")
        .accessibilityAddTraits(isChecked ? [.isSelected] : [])
    }

    private var borderColor: Color {
        isSelectedHint ? Theme.accent : Theme.border(for: contrast)
    }
}
