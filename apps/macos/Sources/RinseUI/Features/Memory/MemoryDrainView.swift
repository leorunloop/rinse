import RinseContract
import SwiftUI

/// 概览页内整页内存释放：无损缓存回收、膨胀子进程重置与诚实指标。
struct MemoryDrainView: View {
    @Bindable var model: MemoryDrainModel
    let isFullScreen: Bool
    let onBack: () -> Void

    @Environment(\.colorSchemeContrast) private var contrast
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
                VStack(alignment: .leading, spacing: Theme.cardGap) {
                    MemoryDrainHeroCard(
                        model: model,
                        memory: memory,
                        contrast: contrast
                    ) {
                        confirmingPID = nil
                        confirmingGroupID = nil
                        Task { await model.reclaimCaches() }
                    }

                    if case .failed(let message) = model.phase {
                        inlineFailure(message)
                    }

                    MemoryDrainRows(
                        model: model,
                        confirmingPID: $confirmingPID,
                        confirmingGroupID: $confirmingGroupID
                    )
                    .frame(maxHeight: .infinity, alignment: .top)
                }
                .pageContentFrame()
            } else {
                stateContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .pageContentFrame()
            }
        }
        .floatingToast(activeToast, onDismiss: dismissActiveToast)
        .task {
            if !model.isBusy {
                await model.load()
            }
        }
    }

    private var activeToast: FloatingToastItem? {
        if let result = model.lastDrainResult {
            return toast(for: result)
        }
        if let notice = model.resetNotice {
            return toast(for: notice)
        }
        return nil
    }

    private func dismissActiveToast() {
        if model.lastDrainResult != nil {
            model.dismissDrainResult()
        } else if model.resetNotice != nil {
            model.dismissResetNotice()
        }
    }

    private func toast(for result: MemoryDrainResult) -> FloatingToastItem {
        switch result.cacheReclaimStatus {
        case .succeeded:
            return FloatingToastItem(
                id: "drain:succeeded:\(result.after.fileCacheBytes):\(result.after.usedBytes)",
                tone: .success,
                message: successMessage(for: result),
                autoDismissSeconds: Theme.toastSuccessDurationSeconds
            )
        case .cancelled:
            return FloatingToastItem(
                id: "drain:cancelled",
                tone: .neutral,
                message: "已取消缓存回收",
                autoDismissSeconds: Theme.toastNeutralDurationSeconds
            )
        case .failed(let reason):
            return FloatingToastItem(
                id: "drain:failed:\(reason)",
                tone: .danger,
                message: "缓存回收未完成：\(reason)",
                autoDismissSeconds: nil
            )
        }
    }

    private func successMessage(for result: MemoryDrainResult) -> String {
        let reclaimedCache =
            result.fileCacheDeltaBytes > 0
            ? UInt64(result.fileCacheDeltaBytes)
            : 0
        let afterUsed = DisplayFormat.byteCount(result.after.usedBytes)

        if reclaimedCache > 0, result.freedUsedBytes > 0 {
            return "已回收 \(DisplayFormat.byteCount(reclaimedCache)) 缓存 · 已用降至 \(afterUsed)"
        }
        if reclaimedCache > 0 {
            return "已回收 \(DisplayFormat.byteCount(reclaimedCache)) 文件缓存 · 已用内存未变"
        }
        if result.freedUsedBytes > 0 {
            return "已释放 \(DisplayFormat.byteCount(result.freedUsedBytes)) 内存 · 已用降至 \(afterUsed)"
        }
        return "缓存回收完成 · 已用内存未变"
    }

    private func toast(for notice: String) -> FloatingToastItem {
        if notice.contains("失败") {
            return FloatingToastItem(
                id: "reset:danger:\(notice)",
                tone: .danger,
                message: notice,
                autoDismissSeconds: nil
            )
        }
        if notice.contains("已取消") {
            return FloatingToastItem(
                id: "reset:neutral:\(notice)",
                tone: .neutral,
                message: notice,
                autoDismissSeconds: Theme.toastNeutralDurationSeconds
            )
        }
        return FloatingToastItem(
            id: "reset:success:\(notice)",
            tone: .success,
            message: notice,
            autoDismissSeconds: Theme.toastSuccessDurationSeconds
        )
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

            Text("释放内存")
                .font(Theme.fontAction)
                .foregroundStyle(Theme.textPrimary)
                .accessibilityAddTraits(.isHeader)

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
