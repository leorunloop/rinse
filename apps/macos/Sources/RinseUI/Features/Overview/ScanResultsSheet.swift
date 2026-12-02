import AppKit
import RinseContract
import SwiftUI

/// 只读扫描结果抽屉：延续统一 A 纸画布美学，支持按入选、全部候选、已跳过切换与在 Finder 中显示。
struct ScanResultsSheet: View {
    private enum ResultFilter: CaseIterable {
        case selected
        case all
        case skipped
    }

    private static let sheetWidth: CGFloat = 720
    private static let sheetHeight: CGFloat = 480

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var filterNamespace
    @State private var filter: ResultFilter = .selected

    let scan: CompletedScan
    private let sortedAllFindings: [Finding]
    private let sortedSelectedFindings: [Finding]

    init(scan: CompletedScan) {
        self.scan = scan
        let sorted = scan.plan.findings.sorted { $0.bytes > $1.bytes }
        self.sortedAllFindings = sorted
        self.sortedSelectedFindings = sorted.filter { scan.selectedFindingIDs.contains($0.id) }
    }

    var body: some View {
        VStack(spacing: 0) {
            headerSection
                .background(Theme.surface)

            Hairline()

            listSection
                .background(Theme.paperSurface)

            Hairline()

            footerSection
                .background(Theme.surface)
        }
        .frame(width: Self.sheetWidth, height: Self.sheetHeight)
        .background(Theme.surface)
    }

    private var headerSection: some View {
        let plan = scan.plan
        let amount = DisplayFormat.byteCount(plan.reclaimableBytes)
        let reclaimableTitle = plan.isLowerBound ? "至少约 \(amount)" : "可回收 \(amount)"

        return VStack(alignment: .leading, spacing: Theme.spacing12) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.spacing12) {
                Text(plan.panel.label)
                    .font(Theme.fontTitle)
                    .foregroundStyle(Theme.textPrimary)

                Text(reclaimableTitle)
                    .font(Theme.fontTitle)
                    .foregroundStyle(Theme.accent)
                    .monospacedDigit()

                Spacer(minLength: Theme.spacing12)

                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(Theme.fontCaption)
                        .foregroundStyle(Theme.textTertiary(for: contrast))
                        .padding(Theme.spacing4)
                }
                .buttonStyle(.plain)
                .help("关闭 (Esc)")
                .accessibilityLabel("关闭结果预览")
            }

            Text(headerSubtitle(plan: plan))
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textSecondary)
                .monospacedDigit()
                .lineLimit(1)

            filterBar(plan: plan)

            if plan.isLowerBound {
                Text(incompleteNotice(scanStats: plan.scan))
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, Theme.spacing24)
        .padding(.vertical, Theme.spacing16)
    }

    private func filterBar(plan: Plan) -> some View {
        let selectedCount = DisplayFormat.groupedCount(UInt64(sortedSelectedFindings.count))
        let allCount = DisplayFormat.groupedCount(UInt64(plan.findings.count))
        let skippedCount = DisplayFormat.groupedCount(UInt64(plan.skipped.count))

        return HStack(spacing: Theme.spacing2) {
            filterButton(.selected, title: "已入选（\(selectedCount)）")
            filterButton(.all, title: "全部候选（\(allCount)）")
            filterButton(.skipped, title: "已跳过（\(skippedCount)）")
        }
        .padding(Theme.segmentedPadding)
        .background(Theme.segmentedTrack)
        .clipShape(Capsule())
    }

    private func filterButton(_ target: ResultFilter, title: String) -> some View {
        let isSelected = filter == target

        return Button {
            if reduceMotion {
                filter = target
            } else {
                withAnimation(.easeOut(duration: Theme.transitionDuration)) {
                    filter = target
                }
            }
        } label: {
            Text(title)
                .font(Theme.fontCaption)
                .foregroundStyle(isSelected ? Theme.textPrimary : Theme.textSecondary)
                .monospacedDigit()
                .padding(.horizontal, Theme.spacing12)
                .padding(.vertical, Theme.spacing4)
                .background {
                    if isSelected {
                        Capsule()
                            .fill(Theme.surface)
                            .matchedGeometryEffect(id: "scanResultFilter", in: filterNamespace)
                            .shadow(
                                color: Theme.cardShadow,
                                radius: Theme.segmentedShadowRadius,
                                x: 0,
                                y: Theme.segmentedShadowY
                            )
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder private var listSection: some View {
        switch filter {
        case .selected:
            findingsList(sortedSelectedFindings, emptyTitle: "当前档位下没有入选项目", emptyDetail: "可切换到「全部候选」或「已跳过」查看详情。")
        case .all:
            findingsList(sortedAllFindings, emptyTitle: "没有扫描到候选项", emptyDetail: "当前档位规则下未发现符合条件的缓存或残留。")
        case .skipped:
            skippedList(scan.plan.skipped)
        }
    }

    @ViewBuilder
    private func findingsList(_ findings: [Finding], emptyTitle: String, emptyDetail: String) -> some View {
        if findings.isEmpty {
            CenteredMessage(title: emptyTitle, detail: emptyDetail) {
                Image(systemName: "tray")
                    .font(Theme.fontMessageIcon)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                    .accessibilityHidden(true)
            }
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(findings) { finding in
                        SheetFindingRow(
                            finding: finding,
                            home: scan.home,
                            isSelected: scan.selectedFindingIDs.contains(finding.id)
                        )
                    }
                }
                .padding(.horizontal, Theme.spacing24)
            }
            .scrollIndicators(.automatic)
        }
    }

    @ViewBuilder
    private func skippedList(_ skipped: [SkipNote]) -> some View {
        if skipped.isEmpty {
            CenteredMessage(title: "没有跳过的候选项", detail: "扫描发现的候选项均已进入处理列表。") {
                Image(systemName: "checkmark.circle")
                    .font(Theme.fontMessageIcon)
                    .foregroundStyle(Theme.accent)
                    .accessibilityHidden(true)
            }
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(skipped.enumerated()), id: \.offset) { index, note in
                        SheetSkippedRow(index: index + 1, note: note)
                    }
                }
                .padding(.horizontal, Theme.spacing24)
            }
            .scrollIndicators(.automatic)
        }
    }

    private var footerSection: some View {
        HStack {
            Text("只读预览：当前版本不删除任何文件")
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textTertiary(for: contrast))
            Spacer(minLength: Theme.spacing16)
            Button("完成") {
                dismiss()
            }
            .buttonStyle(GhostButtonStyle())
            .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, Theme.spacing24)
        .padding(.vertical, Theme.spacing12)
    }

    private func headerSubtitle(plan: Plan) -> String {
        var parts: [String] = []
        if let reason = plan.dispatch.reasons.first, !reason.isEmpty {
            parts.append(reason)
        }
        parts.append(DisplayFormat.clockTime(unixSeconds: plan.generatedAtUnix))
        parts.append("\(DisplayFormat.groupedCount(plan.scan.files)) 文件")
        parts.append(DisplayFormat.seconds(milliseconds: plan.scan.elapsedMs))
        if plan.scan.unreadableDirs > 0 {
            parts.append("\(DisplayFormat.groupedCount(plan.scan.unreadableDirs)) 个目录不可读")
        }
        return parts.joined(separator: " · ")
    }

    private func incompleteNotice(scanStats: ScanStats) -> String {
        if scanStats.isPartial {
            return "提示：已达时间预算提前收尾，部分目标最多保留前 500 项，结果按「至少约」口径展示"
        }
        return "提示：存在 \(DisplayFormat.groupedCount(scanStats.unreadableDirs)) 个不可读目录，部分目标最多保留前 500 项，结果按「至少约」口径展示"
    }
}

private struct SheetFindingRow: View {
    private static let rowHeight: CGFloat = 34
    private static let sizeWidth: CGFloat = 80
    private static let kindWidth: CGFloat = 88
    private static let ageWidth: CGFloat = 56
    private static let revealWidth: CGFloat = 24

    @Environment(\.colorSchemeContrast) private var contrast
    @State private var isHovered = false

    let finding: Finding
    let home: String
    let isSelected: Bool

    var body: some View {
        HStack(spacing: Theme.spacing12) {
            HStack(spacing: Theme.spacing4) {
                StatusDot(color: isSelected ? Theme.accent : .clear)
                Text(DisplayFormat.byteCount(finding.bytes))
                    .font(Theme.fontTableNumber)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .frame(width: Self.sizeWidth)

            Text(DisplayFormat.shortPath(finding.path, home: home))
                .font(Theme.fontBody)
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(finding.path)

            Spacer(minLength: Theme.spacing8)

            Text(finding.kind.label)
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textTertiary(for: contrast))
                .lineLimit(1)
                .frame(width: Self.kindWidth, alignment: .leading)

            RiskChip(risk: finding.risk)

            Text(DisplayFormat.age(days: finding.ageDays))
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textSecondary)
                .monospacedDigit()
                .frame(width: Self.ageWidth, alignment: .trailing)

            Button {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: finding.path)])
            } label: {
                Image(systemName: "folder")
                    .font(Theme.fontInlineIcon)
                    .foregroundStyle(isHovered ? Theme.textPrimary : Theme.textTertiary(for: contrast))
                    .frame(width: Self.revealWidth, height: Self.revealWidth)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("在 Finder 中显示")
            .accessibilityLabel("在 Finder 中显示 \(DisplayFormat.shortPath(finding.path, home: home))")
        }
        .frame(height: Self.rowHeight)
        .overlay(alignment: .bottom) {
            Hairline(color: Theme.borderSubtle)
        }
        .onHover { hovering in
            isHovered = hovering
        }
    }
}

private struct SheetSkippedRow: View {
    private static let rowHeight: CGFloat = 34
    private static let indexWidth: CGFloat = 44

    @Environment(\.colorSchemeContrast) private var contrast

    let index: Int
    let note: SkipNote

    var body: some View {
        HStack(spacing: Theme.spacing12) {
            Text("#\(index)")
                .font(Theme.fontTableNumber)
                .foregroundStyle(Theme.textTertiary(for: contrast))
                .frame(width: Self.indexWidth, alignment: .trailing)

            Text(note.reason)
                .font(Theme.fontBody)
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .help(note.reason)

            Spacer(minLength: 0)
        }
        .frame(height: Self.rowHeight)
        .overlay(alignment: .bottom) {
            Hairline(color: Theme.borderSubtle)
        }
    }
}
