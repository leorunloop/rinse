import RinseContract
import SwiftUI

/// 清理结束后的独立结果页：全部成功时展示「水落平静」光影舞台与自适应明细卡；
/// 存在跳过或失败项时保留左对齐摘要与遗留问题明细表，方便逐条排查或重试。
///
/// 页面不再自带返回按钮：顶栏的 `‹` 与 `Esc` 统一回到扫描结果列表。
struct ScanApplyResultPage: View {
    @Environment(\.colorSchemeContrast) private var contrast

    private static let badgeSize: CGFloat = 32
    private static let summaryMaxWidth: CGFloat = 920
    private static let compactStageThreshold = 3
    private static let compactStageHeight: CGFloat = 232
    private static let spaciousStageMinHeight: CGFloat = 280

    let report: ApplyReport
    /// 扫描根：路径列用它显示 `Caches/Google` 这样的短路径。
    let home: String
    /// 直接重试本批未移出的条目。
    let onRetry: () -> Void
    let onRollback: () -> Void
    let onOpenTrash: () -> Void
    let onDone: () -> Void

    var body: some View {
        let rows = ApplyProblemRow.rows(for: report)

        Group {
            if rows.isEmpty {
                completedView
            } else {
                problemView(rows: rows, digest: ApplySkipDigest.digest(of: report.outcomes))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Theme.background)
        .onExitCommand {
            onDone()
        }
    }

    // MARK: - 全部完成态（水落平静光影舞台 + 自适应明细卡）

    private var completedView: some View {
        let trashed = report.trashedOutcomes
        let isManyItems = trashed.count > Self.compactStageThreshold

        return VStack(spacing: Theme.spacing16) {
            ScanResultCalmStage(
                bytes: report.trashedBytes,
                itemCount: report.trashedCount,
                isCompact: isManyItems
            )
            .frame(maxWidth: .infinity)
            .frame(
                minHeight: isManyItems ? Self.compactStageHeight : Self.spaciousStageMinHeight,
                maxHeight: isManyItems ? Self.compactStageHeight : .infinity
            )

            if !trashed.isEmpty {
                trashedItemsCard(items: trashed, scrollable: isManyItems)
            }

            completionActionBar
        }
        .frame(maxWidth: Self.summaryMaxWidth, maxHeight: .infinity)
        .padding(.bottom, Theme.spacing4)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("全部清理完成，\(trashedCount) 项，约 \(trashedBytes)")
    }

    /// 已移入废纸篓的明细陶瓷卡：少于等于 3 项时紧贴内容收口，超过 3 项时平滑滚动展示。
    private func trashedItemsCard(items: [ApplyOutcome], scrollable: Bool) -> some View {
        VStack(spacing: 0) {
            if scrollable {
                HStack {
                    Text("已移入废纸篓明细 · \(DisplayFormat.groupedCount(UInt64(items.count))) 项")
                        .font(Theme.fontMicro)
                        .foregroundStyle(Theme.textTertiary(for: contrast))
                        .monospacedDigit()
                    Spacer(minLength: Theme.spacing8)
                    Text("体积")
                        .font(Theme.fontMicro)
                        .foregroundStyle(Theme.textTertiary(for: contrast))
                }
                .padding(.horizontal, Theme.spacing20)
                .frame(height: 30)
                .background(Theme.surfaceSubtle)

                Hairline(color: Theme.borderSubtle)

                ScrollView(.vertical) {
                    LazyVStack(spacing: 0) {
                        trashedRows(items: items)
                    }
                }
                .scrollIndicators(.automatic)
            } else {
                VStack(spacing: 0) {
                    trashedRows(items: items)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .frame(maxHeight: scrollable ? .infinity : nil)
        .cardChrome()
    }

    @ViewBuilder
    private func trashedRows(items: [ApplyOutcome]) -> some View {
        ForEach(items) { outcome in
            if outcome.id != items.first?.id {
                Hairline(color: Theme.borderSubtle)
            }
            ScanResultTrashedRow(outcome: outcome, home: home)
        }
    }

    /// 底部左右平衡操作栏：左侧静默撤销，右侧「打开废纸篓」与「返回结果」主按钮。
    private var completionActionBar: some View {
        HStack(spacing: Theme.spacing8) {
            if report.canRollback {
                Button {
                    onRollback()
                } label: {
                    HStack(spacing: Theme.spacing6) {
                        Image(systemName: "arrow.uturn.backward")
                            .font(Theme.fontMicro)
                        Text("撤销本次清理")
                    }
                }
                .buttonStyle(TextButtonStyle())
                .help("按清理日志把已移出的文件放回")
            }

            Spacer(minLength: Theme.spacing16)

            Button("打开废纸篓") {
                onOpenTrash()
            }
            .buttonStyle(SecondaryButtonStyle())
            .help("在 Finder 中打开废纸篓")

            Button("返回结果") {
                onDone()
            }
            .buttonStyle(PrimaryButtonStyle())
        }
    }

    // MARK: - 遗留问题态（有跳过或失败项）

    private func problemView(
        rows: [ApplyProblemRow],
        digest: [ApplySkipDigest.Category]
    ) -> some View {
        VStack(spacing: Theme.cardGap) {
            summary(problemCount: rows.count, digest: digest)
                .frame(maxWidth: Self.summaryMaxWidth, alignment: .leading)

            ApplyProblemTable(
                rows: rows,
                labelHeader: "占用应用 / 原因",
                home: home
            )
            .frame(maxWidth: Self.summaryMaxWidth, maxHeight: .infinity)
        }
    }

    /// 左对齐摘要 + 右侧动作：与 `ScanSummaryHero` 同一套建筑网格。
    private func summary(problemCount: Int, digest: [ApplySkipDigest.Category]) -> some View {
        let title = primaryTitle(problemCount: problemCount, digest: digest)
        let detail = subtitle(digest: digest)

        return HStack(alignment: .center, spacing: Theme.spacing16) {
            HStack(alignment: .center, spacing: Theme.spacing12) {
                statusBadge

                VStack(alignment: .leading, spacing: Theme.spacing4) {
                    titleLine(title: title, problemCount: problemCount)

                    Text(detail)
                        .font(Theme.fontCaption)
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(title)。\(detail)")

            Spacer(minLength: Theme.spacing16)

            actionCluster
        }
    }

    /// 柔底圆角徽章：语义色只出现在图标与淡底上，不再是整块实心大圆球。
    private var statusBadge: some View {
        let tint = movedAnything ? Theme.safe : Theme.caution

        return IconBadge(
            systemName: movedAnything ? "checkmark" : "exclamationmark",
            font: Theme.fontCardIcon,
            foreground: tint,
            background: tint.opacity(Theme.tintFillOpacity),
            size: Self.badgeSize,
            shape: .roundedRect()
        )
    }

    /// 主标题只出现一次；有移出时把体积与遗留数量并到同一基线。
    private func titleLine(title: String, problemCount: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.spacing8) {
            Text(title)
                .font(Theme.fontTitle)
                .foregroundStyle(Theme.textPrimary)

            if movedAnything {
                Text("约 \(trashedBytes)")
                    .font(Theme.fontReadout)
                    .foregroundStyle(Theme.accent)
                    .monospacedDigit()

                if problemCount > 0 {
                    Text("· \(problemCount) 项未移出")
                        .font(Theme.fontCaption)
                        .foregroundStyle(Theme.textTertiary(for: contrast))
                        .monospacedDigit()
                }
            }
        }
    }

    /// 有遗留项时：主按钮直接重试，撤销与废纸篓降为次级文字入口。
    private var actionCluster: some View {
        VStack(alignment: .trailing, spacing: Theme.spacing8) {
            Button("重试清理") {
                onRetry()
            }
            .buttonStyle(PrimaryButtonStyle())
            .help("重新尝试清理这些未移出的条目")

            if movedAnything, report.canRollback {
                HStack(spacing: Theme.spacing12) {
                    Button("撤销") {
                        onRollback()
                    }
                    .buttonStyle(TextButtonStyle())
                    .help("按清理日志把已移出的文件放回")

                    Button("打开废纸篓") {
                        onOpenTrash()
                    }
                    .buttonStyle(TextButtonStyle())
                    .help("在 Finder 中打开废纸篓")
                }
            }
        }
    }

    private func primaryTitle(problemCount: Int, digest: [ApplySkipDigest.Category]) -> String {
        if movedAnything {
            return "已将 \(trashedCount) 项移入废纸篓"
        }
        guard digest.count == 1, let first = digest.first else {
            return "\(problemCount) 项未移出"
        }
        switch first.kind {
        case .inUse: return "\(problemCount) 项因被占用未移出"
        case .vanished: return "\(problemCount) 项在扫描后已不存在"
        case .symlink: return "\(problemCount) 项已变成符号链接"
        case .other: return "\(problemCount) 项未移出"
        }
    }

    private func subtitle(digest: [ApplySkipDigest.Category]) -> String {
        if movedAnything {
            return "部分条目因被占用或校验变化未移出，可关闭对应应用后重试"
        }
        if digest.count == 1, digest.first?.kind == .inUse {
            return "退出正在运行的用户应用后可重试；系统后台服务占用的目录建议跳过"
        }
        return "这些项目在动手前被安全校验拦下，逐条原因见下方表格"
    }

    private var movedAnything: Bool {
        report.trashedCount > 0
    }

    private var trashedCount: String {
        DisplayFormat.groupedCount(report.trashedCount)
    }

    private var trashedBytes: String {
        DisplayFormat.byteCount(report.trashedBytes)
    }
}

/// 已移入废纸篓的单条明细行：域图标 + 双行路径 + 归属微标签 + 体积。
private struct ScanResultTrashedRow: View {
    @Environment(\.colorSchemeContrast) private var contrast

    let outcome: ApplyOutcome
    let home: String

    var body: some View {
        let category = ScanDomain.classifyPath(outcome.path, home: home)
        let shortPath = DisplayFormat.shortPath(outcome.path, home: home)
        let tildePath = DisplayFormat.abbreviatedHomePath(outcome.path, home: home)

        HStack(spacing: Theme.spacing12) {
            Image(systemName: category.icon)
                .font(Theme.fontBody)
                .foregroundStyle(Theme.textTertiary(for: contrast))
                .frame(width: Theme.spacing20, height: Theme.spacing20)

            VStack(alignment: .leading, spacing: Theme.spacing2) {
                Text(shortPath)
                    .font(Theme.fontBodyMedium)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Text(tildePath)
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: Theme.spacing12)

            Text(category.shortLabel)
                .font(Theme.fontMicro)
                .foregroundStyle(Theme.textSecondary)
                .padding(.horizontal, Theme.spacing8)
                .padding(.vertical, Theme.spacing2)
                .background(Theme.surfaceSubtle, in: Capsule())
                .fixedSize()

            Text(DisplayFormat.byteCount(outcome.bytes))
                .font(Theme.fontTableNumber)
                .foregroundStyle(Theme.textPrimary)
                .monospacedDigit()
                .frame(minWidth: 74, alignment: .trailing)
        }
        .padding(.horizontal, Theme.spacing20)
        .padding(.vertical, Theme.spacing12)
    }
}
