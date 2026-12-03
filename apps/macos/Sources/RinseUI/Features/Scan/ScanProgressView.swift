import SwiftUI

/// 扫描进行中主视图：紧凑水线丝绸光谱舞台 + 陶瓷质感 3×2 Bento 卡片。
struct ScanProgressView: View {
    private static let domains = ScanDomain.progressDescriptors()

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObserveInjection private var inject
    @State private var activeDomainIndex = 0
    @State private var hasAppeared = false

    let startedAt: Date

    var body: some View {
        stageContent
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .onAppear {
                hasAppeared = true
            }
            .task(id: reduceMotion) {
                await runFocusLoop()
            }
            .enableInjection()
    }

    private var stageContent: some View {
        VStack(spacing: 0) {
            ScanFluidHorizonView(startedAt: startedAt)
                .layoutPriority(1)

            Spacer(minLength: Theme.spacing16)

            domainBentoGrid(activeIndex: reduceMotion ? -1 : activeDomainIndex)
                .layoutPriority(1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("正在只读扫描 6 个用户目录范围：应用与系统缓存、系统与应用日志、开发构建产物、包管理器缓存、窗口恢复状态、安全分级与选档")
    }

    private func domainBentoGrid(activeIndex: Int) -> some View {
        let columns = ScanStageMetrics.gridColumns
        let firstRow = Array(Self.domains.prefix(columns))
        let secondRow = Array(Self.domains.dropFirst(columns))

        return VStack(spacing: Theme.spacing20) {
            domainRow(firstRow, activeIndex: activeIndex)
            domainRow(secondRow, activeIndex: activeIndex)
        }
    }

    private func domainRow(_ rowDomains: [ScanDomainDescriptor], activeIndex: Int) -> some View {
        HStack(spacing: Theme.spacing16) {
            ForEach(rowDomains) { domain in
                ScanDomainCard(
                    domain: domain,
                    startedAt: startedAt,
                    isActive: domain.index == activeIndex,
                    hasAppeared: hasAppeared,
                    reduceMotion: reduceMotion
                )
            }
        }
    }

    /// 巡检循环：顺序与相位全部来自 ``ScanFocusTimeline``，与上方丝绸光珠同源。
    private func runFocusLoop() async {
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
