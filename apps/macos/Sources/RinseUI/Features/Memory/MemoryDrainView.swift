import RinseContract
import SwiftUI

/// 概览页内整页内存释放：无损缓存回收、膨胀子进程重置与诚实指标。
struct MemoryDrainView: View {
    @Bindable var model: MemoryDrainModel
    let isFullScreen: Bool
    let onBack: () -> Void

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var confirmingPID: Int32?
    @State private var confirmingGroupID: String?

    var body: some View {
        VStack(spacing: 0) {
            MemoryDrainHeaderBar(
                model: model,
                isFullScreen: isFullScreen,
                isConfirming: confirmingPID != nil || confirmingGroupID != nil,
                onBack: handleEscapeOrBack,
                onRefresh: refresh
            )

            if let memory = model.snapshot?.memory {
                VStack(alignment: .leading, spacing: Theme.spacing16) {
                    MemoryDrainHeroCard(
                        model: model,
                        memory: memory,
                        contrast: contrast
                    ) {
                        confirmingPID = nil
                        confirmingGroupID = nil
                        Task { await model.reclaimCaches() }
                    }

                    noticeSlot

                    MemoryDrainRows(
                        model: model,
                        confirmingPID: $confirmingPID,
                        confirmingGroupID: $confirmingGroupID
                    )
                    .frame(maxHeight: .infinity, alignment: .top)
                }
                .padding(.horizontal, Theme.pagePadding)
                .padding(.top, Theme.spacing8)
                .padding(.bottom, Theme.pagePadding)
                .frame(maxWidth: Theme.pageMaxWidth)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            } else {
                stateContent
                    .padding(.horizontal, Theme.pagePadding)
                    .padding(.top, Theme.spacing8)
                    .padding(.bottom, Theme.pagePadding)
                    .frame(maxWidth: Theme.pageMaxWidth)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .animation(reduceMotion ? nil : Theme.gentleSpring, value: model.lastDrainResult)
        .animation(reduceMotion ? nil : Theme.gentleSpring, value: model.resetNotice)
        .task {
            if !model.isBusy {
                await model.load()
            }
        }
    }

    @ViewBuilder private var noticeSlot: some View {
        if let result = model.lastDrainResult {
            MemoryDrainResultBanner(
                result: result,
                onDismiss: model.dismissDrainResult
            )
            .transition(reduceMotion ? .identity : .opacity)
        } else if let notice = model.resetNotice {
            resetNotice(notice)
                .transition(reduceMotion ? .identity : .opacity)
        } else if case .failed(let message) = model.phase {
            inlineFailure(message)
        }
    }

    @ViewBuilder private var stateContent: some View {
        switch model.phase {
        case .idle, .loading:
            loadingState
        case .failed(let message):
            failureState(message)
        case .ready, .draining:
            loadingState
        }
    }

    private func refresh() {
        confirmingPID = nil
        confirmingGroupID = nil
        Task { await model.reload() }
    }

    private func handleEscapeOrBack() {
        guard confirmingPID == nil, confirmingGroupID == nil else {
            confirmingPID = nil
            confirmingGroupID = nil
            return
        }
        onBack()
    }

    private func resetNotice(_ notice: String) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous)

        return HStack(alignment: .center, spacing: Theme.spacing8) {
            Image(systemName: "info.circle")
                .foregroundStyle(Theme.textSecondary)
                .accessibilityHidden(true)
            Text(notice)
                .font(Theme.fontMicro)
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: Theme.spacing8)
            Button(action: model.dismissResetNotice) {
                Image(systemName: "xmark")
            }
            .buttonStyle(IconButtonStyle())
            .accessibilityLabel("关闭重置提示")
        }
        .padding(.horizontal, Theme.spacing16)
        .padding(.vertical, Theme.spacing8)
        .background(Theme.surface, in: shape)
        .overlay {
            shape.strokeBorder(
                Theme.cardBorder(for: contrast, isHovered: false),
                lineWidth: Theme.hairlineWidth
            )
        }
    }

    private var loadingState: some View {
        VStack(spacing: Theme.spacing12) {
            ProgressView()
            Text("正在读取进程足迹与内存快照…")
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Theme.spacing32)
    }

    private func failureState(_ message: String) -> some View {
        CenteredMessage(title: "读取内存快照失败", detail: message) {
            Image(systemName: "exclamationmark.triangle")
                .font(Theme.fontMessageIcon)
                .foregroundStyle(Theme.danger)
                .accessibilityHidden(true)
        } accessory: {
            Button("重试") { Task { await model.load() } }
                .buttonStyle(SecondaryButtonStyle())
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Theme.spacing32)
    }

    private func inlineFailure(_ message: String) -> some View {
        HStack(spacing: Theme.spacing8) {
            Image(systemName: "exclamationmark.triangle")
                .foregroundStyle(Theme.danger)
                .accessibilityHidden(true)
            Text(message)
                .font(Theme.fontMicro)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: Theme.spacing8)
            Button("重试") { Task { await model.load() } }
                .buttonStyle(SecondaryButtonStyle())
        }
        .padding(Theme.spacing12)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radiusChip))
    }

}

/// 释放内存二级页顶栏：返回概览与刷新/说明操作。
private struct MemoryDrainHeaderBar: View {
    @Bindable var model: MemoryDrainModel
    let isFullScreen: Bool
    let isConfirming: Bool
    let onBack: () -> Void
    let onRefresh: () -> Void

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var isShowingInfo = false

    private enum Metrics {
        static let infoWidth: CGFloat = 320
        static let infoLineSpacing: CGFloat = 3
    }

    private static let infoText = """
        释放缓存会通知应用释放内部可丢弃缓存并清理系统文件缓存，不会关闭任何已打开的应用；\
        需一次管理员授权，清理后短时间读盘可能稍慢，文件缓存不计入已用内存百分比。
        """

    var body: some View {
        HStack(alignment: .center, spacing: Theme.spacing2) {
            Button(action: onBack) {
                Image(systemName: "chevron.left")
            }
            .buttonStyle(IconButtonStyle())
            .keyboardShortcut(.cancelAction)
            .disabled(model.isBusy)
            .help(isConfirming ? "取消行内确认 (Esc)" : "返回概览 (Esc)")
            .accessibilityLabel(isConfirming ? "取消行内确认" : "返回概览")

            HStack(spacing: Theme.spacing6) {
                Text("释放内存")
                    .font(Theme.fontAction)
                    .foregroundStyle(Theme.textPrimary)
                    .accessibilityAddTraits(.isHeader)

                if let pressure = model.snapshot?.memory.pressure, pressure != .unknown {
                    MemoryDrainPressureBadge(pressure: pressure)
                }
            }

            Spacer(minLength: Theme.spacing16)

            HStack(spacing: Theme.spacing4) {
                if model.phase == .loading, model.snapshot != nil {
                    ProgressView()
                        .controlSize(.small)
                        .frame(width: Theme.spacing28, height: Theme.spacing28)
                        .accessibilityLabel("正在刷新内存快照")
                } else {
                    Button(action: onRefresh) {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(IconButtonStyle())
                    .disabled(model.phase == .loading || model.isBusy)
                    .accessibilityLabel("重新读取内存快照")
                }

                Button {
                    isShowingInfo.toggle()
                } label: {
                    Image(systemName: "info.circle")
                }
                .buttonStyle(IconButtonStyle())
                .accessibilityLabel("释放说明")
                .popover(isPresented: $isShowingInfo) {
                    Text(Self.infoText)
                        .font(Theme.fontCaption)
                        .foregroundStyle(Theme.textPrimary)
                        .lineSpacing(Metrics.infoLineSpacing)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(width: Metrics.infoWidth, alignment: .leading)
                        .padding(Theme.spacing16)
                        .background(reduceTransparency ? Theme.surface : Color.clear)
                }
            }
        }
        .pageHeaderChrome(isFullScreen: isFullScreen)
    }

}

/// 内存释放页顶部的纯白 Hero：单基线成句、三段式横条与图例。
private struct MemoryDrainHeroCard: View {
    @Bindable var model: MemoryDrainModel
    let memory: MemoryStat
    let contrast: ColorSchemeContrast
    let onReclaim: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Metrics {
        static let legendDotSize: CGFloat = 6
    }

    private struct BarSegment: Identifiable {
        let id: String
        let color: Color
        let bytes: UInt64
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous)

        VStack(alignment: .leading, spacing: Theme.spacing16) {
            HStack(alignment: .center, spacing: Theme.spacing16) {
                headline
                Spacer(minLength: Theme.spacing12)
                reclaimButton
            }
            VStack(alignment: .leading, spacing: Theme.spacing8) {
                memoryBar
                legend
            }
        }
        .padding(Theme.spacing20)
        .background(Theme.surface, in: shape)
        .overlay {
            shape.strokeBorder(
                Theme.cardBorder(for: contrast, isHovered: false),
                lineWidth: Theme.hairlineWidth
            )
        }
        .shadow(
            color: Theme.cardShadow,
            radius: Theme.cardShadowRadius,
            x: 0,
            y: Theme.cardShadowY
        )
    }

    private var headline: some View {
        let parts = DisplayFormat.byteParts(memory.fileCacheBytes)

        return VStack(alignment: .leading, spacing: Theme.spacing4) {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text(parts.value)
                    .font(Theme.fontScanHero)
                    .foregroundStyle(Theme.textPrimary)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .animation(
                        reduceMotion ? nil : .easeOut(duration: Theme.numericTransitionDuration),
                        value: parts.value
                    )
                    .padding(.leading, -Theme.spacing2)

                Text(parts.unit)
                    .font(Theme.fontTitle)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                    .padding(.leading, Theme.spacing6)

                Text("可回收缓存")
                    .font(Theme.fontBodyMedium)
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.leading, Theme.spacing12)
            }
            .lineLimit(1)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("可回收缓存 \(parts.value) \(parts.unit)")

            Text(
                "已用 \(DisplayFormat.oneDecimal(memory.usedPercent))% · "
                    + "\(DisplayFormat.byteCount(memory.usedBytes)) / "
                    + "\(DisplayFormat.byteCount(memory.totalBytes))"
            )
            .font(Theme.fontCaption)
            .foregroundStyle(Theme.textTertiary(for: contrast))
            .monospacedDigit()
            .lineLimit(1)
        }
    }

    @ViewBuilder private var reclaimButton: some View {
        if model.phase == .draining {
            Button(action: {}) {
                HStack(spacing: Theme.spacing8) {
                    ProgressView()
                        .controlSize(.small)
                        .tint(Theme.onAccent)
                    Text("回收中…")
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(true)
            .accessibilityLabel("正在回收缓存")
        } else {
            Button("释放缓存", action: onReclaim)
                .buttonStyle(PrimaryButtonStyle())
                .disabled(!model.canReclaimCaches)
        }
    }

    private var memoryBar: some View {
        let segments = barSegments.filter { $0.bytes > 0 }

        return GeometryReader { geometry in
            let gap = Theme.spacing2 * CGFloat(max(segments.count - 1, 0))
            let available = max(geometry.size.width - gap, 0)
            let total = max(Double(memory.totalBytes), 1)
            let shape = RoundedRectangle(cornerRadius: Theme.radiusSegment, style: .continuous)

            HStack(spacing: Theme.spacing2) {
                ForEach(segments) { segment in
                    Rectangle()
                        .fill(segment.color)
                        .frame(width: available * CGFloat(Double(segment.bytes) / total))
                }
            }
            .frame(width: geometry.size.width, height: Theme.spacing8, alignment: .leading)
            .background(Theme.surfaceRaised)
            .clipShape(shape)
            .overlay {
                if contrast == .increased {
                    shape.strokeBorder(Theme.border(for: contrast), lineWidth: Theme.hairlineWidth)
                }
            }
        }
        .frame(height: Theme.spacing8)
        .animation(reduceMotion ? nil : Theme.gentleSpring, value: memory)
        .accessibilityHidden(true)
    }

    private var barSegments: [BarSegment] {
        [
            BarSegment(
                id: "active",
                color: Theme.swapFill,
                bytes: memory.appBytes + memory.wiredBytes
            ),
            BarSegment(id: "compressed", color: Theme.chartTertiary, bytes: memory.compressedBytes),
            BarSegment(id: "cache", color: Theme.accent, bytes: memory.fileCacheBytes),
        ]
    }

    private var legend: some View {
        HStack(spacing: Theme.spacing16) {
            legendItem(
                color: Theme.swapFill,
                text: "活跃 \(DisplayFormat.byteCount(memory.appBytes + memory.wiredBytes))"
            )
            legendItem(
                color: Theme.chartTertiary,
                text: "压缩 \(DisplayFormat.byteCount(memory.compressedBytes))"
            )
            legendItem(color: Theme.accent, text: "缓存")
            Spacer(minLength: 0)
        }
    }

    private func legendItem(color: Color, text: String) -> some View {
        HStack(spacing: Theme.spacing6) {
            Circle()
                .fill(color)
                .frame(width: Metrics.legendDotSize, height: Metrics.legendDotSize)
            Text(text)
                .font(Theme.fontMicro)
                .foregroundStyle(Theme.textSecondary)
                .monospacedDigit()
                .lineLimit(1)
        }
    }
}
