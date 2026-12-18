import AppKit
import RinseContract
import SwiftUI

/// 空间页 Hero：开放式无框布局，范围切换、快照与刷新、四段构成条与十进制 GB 图例。
///
/// 直接铺在 `Theme.background` 上，与概览页 `StorageHeroZone` 统一，不再套整块白卡。
struct SpaceHeroCard: View {
    @Bindable var space: SpaceViewModel
    let isFullDiskAccess: Bool
    let onChooseDirectory: () -> Void
    let onOpenFDAGuide: () -> Void

    @Environment(\.colorSchemeContrast) private var contrast
    @State private var isShowingInsight = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spacing16) {
            if let volume = space.snapshot?.volume {
                topRow(volume)
                details(volume)
            } else {
                Text("正在准备容量摘要…")
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
            }
        }
    }

    // MARK: 顶部：大号已扫体积 + 范围/项数摘要 + 紧凑操作

    private func topRow(_ volume: SpaceVolumeSummary) -> some View {
        HStack(alignment: .top, spacing: Theme.spacing16) {
            summary(volume)
            Spacer(minLength: Theme.spacing16)
            controls
        }
    }

    private func summary(_ volume: SpaceVolumeSummary) -> some View {
        let parts = DisplayFormat.byteParts(volume.scannedBytes)
        return VStack(alignment: .leading, spacing: Theme.spacing6) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.spacing4) {
                Text(parts.value)
                    .font(Theme.fontHero)
                    .tracking(Theme.trackingHero)
                    .foregroundStyle(Theme.textPrimary)
                    .monospacedDigit()
                Text(parts.unit)
                    .font(Theme.fontTitle)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
            }
            Text(scopeSummaryLine)
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textSecondary)
                .monospacedDigit()
            Text(usageLine(volume))
                .font(Theme.fontMicro)
                .foregroundStyle(Theme.textTertiary(for: contrast))
                .monospacedDigit()
        }
    }

    private var scopeSummaryLine: String {
        "\(space.scopeTitle) · 已扫描 \(DisplayFormat.groupedCount(UInt64(space.totalCount))) 项"
    }

    private var controls: some View {
        HStack(spacing: Theme.spacing8) {
            scopeMenu
            Button(snapshotsButtonTitle) {
                space.openSnapshotsSheet()
            }
            .buttonStyle(SecondaryButtonStyle())
            Button {
                Task { await space.rescan() }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(Theme.fontInlineIcon)
            }
            .buttonStyle(SecondaryButtonStyle())
            .help("重新扫描")
        }
        .fixedSize()
    }

    private var scopeMenu: some View {
        Menu {
            Button("切换目录…") {
                onChooseDirectory()
            }
            .help(isFullDiskAccess ? "选择要只读扫描的目录" : "选择目录后，macOS 可能请求访问权限")
            Divider()
            Button("主目录 (~)") {
                Task { await space.startScan(scope: .home) }
            }
            Button("整个磁盘") {
                Task { await space.startScan(scope: .fullDisk) }
            }
        } label: {
            HStack(spacing: Theme.spacing6) {
                Image(systemName: "scope")
                    .font(Theme.fontMicro)
                Text(space.scopeTitle)
                    .font(Theme.fontCaption)
                Image(systemName: "chevron.down")
                    .font(Theme.fontMicro)
            }
            .foregroundStyle(Theme.textSecondary)
            .padding(.horizontal, Theme.spacing12)
            .padding(.vertical, Theme.spacing6)
            .background(Theme.surfaceSubtle, in: Capsule())
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

    private var snapshotsButtonTitle: String {
        if let count = space.snapshotReport?.snapshots.count, count > 0 {
            return "本地快照 (\(count))"
        }
        return "本地快照"
    }

    // MARK: 下方：构成条 + 图例 + 诊断 + 受限目录提示

    private func details(_ volume: SpaceVolumeSummary) -> some View {
        VStack(alignment: .leading, spacing: Theme.spacing12) {
            SpaceCompositionBar(volume: volume)

            HStack(spacing: Theme.spacing16) {
                legend("已扫描目录", value: volume.scannedBytes, color: Theme.spaceCompositionScanned)
                legend("未扫描或受保护", value: volume.unscannedOrProtectedBytes, color: Theme.spaceCompositionUnscanned)
                legend("APFS 可清除空间", value: volume.purgeableBytes, color: Theme.spaceCompositionPurgeable)
                legend("真实可用空间", value: volume.availableBytes, color: Theme.spaceCompositionAvailable)
            }
            .lineLimit(1)

            if let insight = space.insightReport {
                insightBar(insight)
            }

            if volume.inaccessibleDirCount > 0 {
                HStack(spacing: Theme.spacing6) {
                    Image(systemName: "lock")
                        .font(Theme.fontMicro)
                    Text("\(DisplayFormat.groupedCount(volume.inaccessibleDirCount)) 个目录受权限限制，未计入扫描体积")
                        .font(Theme.fontMicro)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: Theme.spacing8)
                    if !isFullDiskAccess {
                        Button("前往系统设置", action: onOpenFDAGuide)
                            .buttonStyle(.plain)
                            .font(Theme.fontMicro)
                            .foregroundStyle(Theme.accent)
                    }
                }
                .foregroundStyle(Theme.textTertiary(for: contrast))
            }
        }
    }

    private func usageLine(_ volume: SpaceVolumeSummary) -> String {
        guard volume.totalBytes > 0 else { return "容量未知" }
        let used =
            volume.totalBytes > volume.availableBytes
            ? volume.totalBytes - volume.availableBytes
            : 0
        let percent = Double(used) / Double(volume.totalBytes) * 100
        return
            "已用 \(DisplayFormat.percent(percent)) · \(DisplayFormat.byteCount(used)) / \(DisplayFormat.byteCount(volume.totalBytes))"
    }

    private func insightBar(_ insight: SpaceInsightReport) -> some View {
        HStack(alignment: .center, spacing: Theme.spacing8) {
            Image(systemName: "lightbulb")
                .font(Theme.fontMicro)
                .foregroundStyle(Theme.accent)
            Text(insight.headline)
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(2)
            Spacer(minLength: Theme.spacing8)
            Button {
                isShowingInsight.toggle()
            } label: {
                Image(systemName: "info.circle")
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
            }
            .buttonStyle(.plain)
            .help("查看诊断口径与 APFS Clone 边界")
            .popover(isPresented: $isShowingInsight, arrowEdge: .bottom) {
                insightPopover(insight)
            }
        }
        .padding(.horizontal, Theme.spacing12)
        .padding(.vertical, Theme.spacing8)
        .background(Theme.surfaceSubtle, in: RoundedRectangle(cornerRadius: Theme.radiusChip))
    }

    private func insightPopover(_ insight: SpaceInsightReport) -> some View {
        VStack(alignment: .leading, spacing: Theme.spacing8) {
            Text(insight.headline)
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textPrimary)
            ForEach(Array(insight.notes.enumerated()), id: \.offset) { _, note in
                Text(note)
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(Theme.spacing16)
        .frame(width: Theme.spaceInsightPopoverWidth, alignment: .leading)
    }

    private func legend(_ title: String, value: UInt64, color: Color) -> some View {
        HStack(spacing: Theme.spacing4) {
            Circle()
                .fill(color)
                .frame(width: Theme.spaceLegendDot, height: Theme.spaceLegendDot)
            Text("\(title) \(DisplayFormat.byteCount(value))")
                .font(Theme.fontMicro)
                .foregroundStyle(Theme.textTertiary(for: contrast))
        }
    }
}

/// 无底轨的四段空间构成条。
private struct SpaceCompositionBar: View {
    let volume: SpaceVolumeSummary

    var body: some View {
        GeometryReader { proxy in
            let total = compositionTotal
            let width = proxy.size.width
            let segmentWidth = max(0, width - Theme.spacingSegmentGap * 3)
            HStack(spacing: Theme.spacingSegmentGap) {
                segment(width: segmentWidth * ratio(volume.scannedBytes, total), color: Theme.spaceCompositionScanned)
                segment(
                    width: segmentWidth * ratio(volume.unscannedOrProtectedBytes, total),
                    color: Theme.spaceCompositionUnscanned)
                segment(
                    width: segmentWidth * ratio(volume.purgeableBytes, total), color: Theme.spaceCompositionPurgeable)
                segment(
                    width: segmentWidth * ratio(volume.availableBytes, total), color: Theme.spaceCompositionAvailable)
            }
        }
        .frame(height: Theme.spaceBarHeight)
        .clipShape(RoundedRectangle(cornerRadius: Theme.radiusSegment))
    }

    private func ratio(_ value: UInt64, _ total: UInt64) -> CGFloat {
        max(0, min(1, CGFloat(value) / CGFloat(total)))
    }

    private var compositionTotal: UInt64 {
        var sum = volume.scannedBytes
        for value in [
            volume.unscannedOrProtectedBytes,
            volume.purgeableBytes,
            volume.availableBytes,
        ] {
            let (next, overflow) = sum.addingReportingOverflow(value)
            if overflow { return UInt64.max }
            sum = next
        }
        return max(1, max(volume.totalBytes, sum))
    }

    private func segment(width: CGFloat, color: Color) -> some View {
        Rectangle()
            .fill(color)
            .frame(width: max(0, width))
    }
}

/// 选择只读扫描目录的原生面板。
enum SpaceDirectoryPicker {
    @MainActor
    static func choose() -> String? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "扫描此目录"
        panel.message = "选择要只读分析的目录"
        return panel.runModal() == .OK ? panel.url?.path : nil
    }
}
