import SwiftUI

/// 清理主舞台（待扫描 / 扫描中合一）：同一套开放式头部 + 水线丝绸舞台 + 3×2 陶瓷浮卡，
/// 点击「开始扫描」后原地唤醒，顶部高度、水线位置与 6 张卡片零跳变。
struct ScanProgressView: View {
    private static let domains = ScanDomain.progressDescriptors()

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObserveInjection private var inject
    @State private var activeDomainIndex = 0
    @State private var hasAppeared = false

    /// `nil` 为待扫描静水态，非空为扫描巡检态。
    let startedAt: Date?
    let canScan: Bool
    let onStartScan: () -> Void

    private var isScanning: Bool {
        startedAt != nil
    }

    var body: some View {
        stageContent
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .onAppear {
                hasAppeared = true
            }
            .task(id: startedAt) {
                guard let startedAt else {
                    activeDomainIndex = 0
                    return
                }
                await runFocusLoop(startedAt: startedAt)
            }
            .enableInjection()
    }

    private var stageContent: some View {
        VStack(alignment: .leading, spacing: Theme.cardGap) {
            stageHeader

            ScanFluidHorizonView(startedAt: startedAt)
                .layoutPriority(1)

            domainBentoGrid
                .layoutPriority(1)
        }
        .accessibilityElement(children: isScanning ? .ignore : .contain)
        .accessibilityLabel(
            isScanning
                ? "正在只读扫描 6 个用户目录范围：应用与系统缓存、系统与应用日志、开发构建产物、包管理器缓存、窗口恢复状态、安全分级与选档"
                : "只读扫描冗余空间，涵盖 6 类系统与开发缓存目录"
        )
    }

    /// 开放式顶部栏：待扫描与扫描中保持完全相同的高度，按钮仅做透明度退场以避免整页上下跳动。
    private var stageHeader: some View {
        HStack(alignment: .center, spacing: Theme.spacing16) {
            VStack(alignment: .leading, spacing: Theme.spacing4) {
                Text(isScanning ? "正在只读扫描冗余空间" : "只读扫描冗余空间")
                    .font(Theme.fontMetric)
                    .foregroundStyle(Theme.textPrimary)

                Text("检视 6 类系统与开发缓存 · 不改动任何文件，清理均进废纸篓可撤销")
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textSecondary)
            }

            Spacer(minLength: Theme.spacing16)

            Button("开始扫描", action: onStartScan)
                .buttonStyle(PrimaryButtonStyle())
                .disabled(!canScan || isScanning)
                .opacity(isScanning ? 0 : 1)
                .allowsHitTesting(!isScanning)
                .accessibilityHidden(isScanning)
                .animation(
                    reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration),
                    value: isScanning
                )
        }
    }

    private var domainBentoGrid: some View {
        let columns = ScanStageMetrics.gridColumns
        let firstRow = Array(Self.domains.prefix(columns))
        let secondRow = Array(Self.domains.dropFirst(columns))
        let activeIndex = isScanning && !reduceMotion ? activeDomainIndex : -1
        let cardReduceMotion = isScanning && reduceMotion

        return VStack(spacing: Theme.cardGap) {
            domainRow(firstRow, activeIndex: activeIndex, cardReduceMotion: cardReduceMotion)
            domainRow(secondRow, activeIndex: activeIndex, cardReduceMotion: cardReduceMotion)
        }
    }

    private func domainRow(
        _ rowDomains: [ScanDomainDescriptor],
        activeIndex: Int,
        cardReduceMotion: Bool
    ) -> some View {
        HStack(spacing: Theme.cardGap) {
            ForEach(rowDomains) { domain in
                ScanDomainCard(
                    domain: domain,
                    startedAt: startedAt ?? .distantPast,
                    isActive: domain.index == activeIndex,
                    hasAppeared: hasAppeared,
                    reduceMotion: cardReduceMotion
                )
            }
        }
    }

    /// 巡检循环：顺序与相位全部来自 ``ScanFocusTimeline``，与上方丝绸光珠同源。
    private func runFocusLoop(startedAt: Date) async {
        guard !reduceMotion else {
            activeDomainIndex = 0
            return
        }

        while !Task.isCancelled {
            let elapsed = max(0, Date().timeIntervalSince(startedAt))
            let nextIndex = ScanFocusTimeline.domainIndex(at: elapsed)

            if nextIndex != activeDomainIndex {
                withAnimation(ScanStageMetrics.cardAnimation) {
                    activeDomainIndex = nextIndex
                }
            }

            try? await Task.sleep(for: .seconds(ScanFocusTimeline.secondsUntilNextStep(at: elapsed)))
        }
    }
}
