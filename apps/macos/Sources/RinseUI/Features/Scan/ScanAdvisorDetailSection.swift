import RinseContract
import SwiftUI

/// 当前待清理勾选集合的「持久净释放 vs 短期反弹」估算结果。
struct ScanSavingsEstimate: Equatable {
    let totalBytes: UInt64
    let durableBytes: UInt64
    let reboundBytes: UInt64
}

/// 全局顾问卡中的「持久 / 缓存」两段式细条与单行图例：去掉重复的大号总量数字，聚焦清理质量。
struct ScanSavingsBarSection: View {
    private static let barHeight: CGFloat = 5
    private static let minSegmentWidth: CGFloat = 6
    private static let barCornerRadius: CGFloat = 2.5

    let estimate: ScanSavingsEstimate

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spacing6) {
            proportionBar

            HStack(spacing: Theme.spacing12) {
                legendItem(color: Theme.accent, label: "持久", bytes: estimate.durableBytes)
                legendItem(color: Theme.borderSubtle, label: "缓存", bytes: estimate.reboundBytes)
                Spacer(minLength: 0)
            }
        }
        .help("持久为更新包与旧迁移等零副作用残留；缓存为应用或包管理器的可重建缓存。")
    }

    private var proportionBar: some View {
        GeometryReader { geometry in
            let segments: [(color: Color, share: Double)] = [
                (Theme.accent, Double(estimate.durableBytes)),
                (Theme.borderSubtle, Double(estimate.reboundBytes)),
            ].compactMap { color, bytes in
                guard bytes > 0, estimate.totalBytes > 0 else { return nil }
                return (color, bytes / Double(estimate.totalBytes))
            }
            let rects = SegmentedBarLayout.segments(
                shares: segments.map(\.share),
                totalWidth: geometry.size.width,
                minWidth: Self.minSegmentWidth,
                gap: Theme.spacingSegmentGap
            )
            let shape = RoundedRectangle(cornerRadius: Self.barCornerRadius, style: .continuous)

            ZStack(alignment: .leading) {
                ForEach(rects, id: \.index) { rect in
                    shape
                        .fill(segments[rect.index].color)
                        .frame(width: rect.width, height: Self.barHeight)
                        .offset(x: rect.minX)
                }
            }
        }
        .frame(height: Self.barHeight)
    }

    private func legendItem(color: Color, label: String, bytes: UInt64) -> some View {
        HStack(spacing: Theme.spacing4) {
            StatusDot(color: color, diameter: StatusDot.badgeDiameter)
            Text("\(label) \(DisplayFormat.byteCount(bytes))")
                .font(Theme.fontMicro)
                .foregroundStyle(Theme.textSecondary)
                .monospacedDigit()
                .lineLimit(1)
        }
    }
}

/// 右侧检视栏中的「单项深度检视」模型：聚焦核心结论、风险标签与本地一层目录构成。
struct ScanInspectedFinding: Equatable {
    let finding: Finding
    let home: String
    let category: ScanResultCategory
    let advice: ScanFindingAdvice?
    let delta: ScanFindingDelta?
}

struct ScanAdvisorFindingDetailBody: View {
    private static let headlineSize: CGFloat = 22
    private static let bodyLineSpacing: CGFloat = 3.5

    @Environment(\.colorSchemeContrast) private var contrast
    @State private var breakdown: ScanDirectoryBreakdown?

    let item: ScanInspectedFinding
    let isAnalyzingThisFinding: Bool
    let diagnosisError: String?

    var body: some View {
        let shortPath = DisplayFormat.shortPath(item.finding.path, home: item.home)
        let tildePath = DisplayFormat.abbreviatedHomePath(item.finding.path, home: item.home)

        VStack(alignment: .leading, spacing: Theme.spacing16) {
            VStack(alignment: .leading, spacing: Theme.spacing4) {
                HStack(alignment: .center, spacing: Theme.spacing8) {
                    Text(verdictHeadline)
                        .font(.system(size: Self.headlineSize, weight: .bold))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)

                    Spacer(minLength: Theme.spacing4)

                    RiskChip(risk: item.finding.risk)
                }

                Button {
                    FinderActions.reveal(path: item.finding.path)
                } label: {
                    Text("\(shortPath) · \(DisplayFormat.byteCount(item.finding.bytes))")
                        .font(Theme.fontCaption)
                        .foregroundStyle(Theme.textSecondary)
                        .monospacedDigit()
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                .buttonStyle(PressedOpacityButtonStyle())
                .help("\(tildePath)（点击在 Finder 中显示）")

                if let delta = item.delta {
                    Text(delta.detailSentence)
                        .font(Theme.fontMicro)
                        .foregroundStyle(Theme.caution)
                        .monospacedDigit()
                        .padding(.top, Theme.spacing2)
                }
            }

            explanationBlock

            if let breakdown, !breakdown.segments.isEmpty {
                ScanDirectoryBreakdownSection(breakdown: breakdown)
            }
        }
        .task(id: item.finding.id) {
            breakdown = nil
            let targetPath = item.finding.path
            let result = await Task.detached(priority: .utility) {
                ScanFindingMetadataSampler.directoryBreakdown(at: targetPath)
            }.value
            guard !Task.isCancelled else { return }
            breakdown = result
        }
    }

    @ViewBuilder
    private var explanationBlock: some View {
        VStack(alignment: .leading, spacing: Theme.spacing6) {
            if isAnalyzingThisFinding {
                HStack(spacing: Theme.spacing6) {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(Theme.accent)
                    Text("正在抽样目录元数据诊断…")
                        .font(Theme.fontMicro)
                        .foregroundStyle(Theme.textSecondary)
                }
            } else {
                Text(explanationText)
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textSecondary)
                    .lineSpacing(Self.bodyLineSpacing)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let diagnosisError, !diagnosisError.isEmpty {
                Text(diagnosisError)
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.caution)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var verdictHeadline: String {
        if let advice = item.advice {
            switch advice.tier {
            case .zeroSideEffect: return "放心清理"
            case .rebuildableCache: return "按需清理"
            case .keepActive: return "建议保留"
            }
        }
        return item.finding.risk == .safe ? "可安全清理" : "谨慎确认"
    }

    private var explanationText: String {
        if let detail = item.advice?.detail, !detail.isEmpty {
            return detail
        }
        if item.advice?.tier == .keepActive {
            let age = DisplayFormat.age(days: item.finding.ageDays)
            return "\(age)活跃，\(item.category.impactDetail)"
        }
        return item.category.impactDetail
    }

}

/// 单项检视栏的「目录构成」分段比例条与 Top 3 图例（呼应顶部构成条设计语言）。
private struct ScanDirectoryBreakdownSection: View {
    private static let barHeight: CGFloat = 6
    private static let minSegmentWidth: CGFloat = 6
    private static let barCornerRadius: CGFloat = 3
    private static let segmentPalette: [Color] = [
        Theme.accent,
        Theme.purgeableTint,
        Theme.swapFill,
        Theme.borderSubtle,
    ]

    @Environment(\.colorSchemeContrast) private var contrast

    let breakdown: ScanDirectoryBreakdown

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spacing8) {
            HStack(spacing: Theme.spacing4) {
                Text("目录构成")
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                Spacer(minLength: Theme.spacing4)
                Text("\(DisplayFormat.groupedCount(UInt64(breakdown.totalChildCount))) 项")
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                    .monospacedDigit()
            }

            segmentedBar

            VStack(spacing: Theme.spacing6) {
                ForEach(Array(breakdown.segments.enumerated()), id: \.element.id) { index, segment in
                    HStack(spacing: Theme.spacing6) {
                        StatusDot(
                            color: color(at: index),
                            diameter: StatusDot.badgeDiameter
                        )

                        Text(segment.name)
                            .font(Theme.fontCaption)
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(1)
                            .truncationMode(.middle)

                        Spacer(minLength: Theme.spacing4)

                        Text(DisplayFormat.byteCount(segment.bytes))
                            .font(Theme.fontCaption)
                            .foregroundStyle(Theme.textSecondary)
                            .monospacedDigit()
                            .fixedSize()
                    }
                }
            }
        }
    }

    private var segmentedBar: some View {
        GeometryReader { geometry in
            let rects = SegmentedBarLayout.segments(
                shares: breakdown.segments.map(\.share),
                totalWidth: geometry.size.width,
                minWidth: Self.minSegmentWidth,
                gap: Theme.spacingSegmentGap
            )
            let shape = RoundedRectangle(cornerRadius: Self.barCornerRadius, style: .continuous)

            ZStack(alignment: .leading) {
                ForEach(rects, id: \.index) { item in
                    shape
                        .fill(color(at: item.index))
                        .frame(width: item.width, height: Self.barHeight)
                        .offset(x: item.minX)
                }
            }
        }
        .frame(height: Self.barHeight)
    }

    private func color(at index: Int) -> Color {
        Self.segmentPalette[min(index, Self.segmentPalette.count - 1)]
    }
}
