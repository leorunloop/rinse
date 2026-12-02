import RinseContract
import SwiftUI

/// 首页（A 纸器物仪表台）：1（开放存储主区）→ 3（核心遥测浮卡）→ 2（无框双栏进程榜）→ 1（极简铭牌页脚）。
struct OverviewView: View {
    private static let readableMaxWidth: CGFloat = 1_180

    let model: AppModel
    let isFullScreen: Bool

    var body: some View {
        VStack(spacing: 0) {
            OverviewHeaderBar(model: model, isFullScreen: isFullScreen)

            VStack(spacing: Theme.spacing20) {
                Spacer(minLength: 0)

                StorageHeroZone(model: model)
                    .frame(maxWidth: .infinity)

                alertBannerIfNeeded

                OverviewLiveColumns(model: model)
                    .frame(maxWidth: .infinity)

                OverviewProcessesBand(model: model)
                    .frame(maxWidth: .infinity)

                SystemInfoFooter(model: model)
                    .frame(maxWidth: .infinity)
            }
            .frame(maxWidth: Self.readableMaxWidth)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .ignoresSafeArea(.container, edges: .top)
        .toolbar {
            toolbarAnchor
        }
        .toolbarBackground(.hidden, for: .windowToolbar)
        .background(Theme.background)
        .onChange(of: model.scanPhase) { oldPhase, newPhase in
            if oldPhase == .scanning, newPhase == .done {
                CompletionChime.playIfEnabled()
            }
        }
    }

    @ViewBuilder private var alertBannerIfNeeded: some View {
        if let incompatibility = model.engineIncompatibilityMessage {
            MiddleAlertStrip(message: "内核版本不兼容，已停用实时采样与扫描：\(incompatibility)", retryAction: nil)
                .padding(.horizontal, Theme.spacing32)
        } else if let statusError = model.statusError {
            MiddleAlertStrip(message: statusError) {
                Task {
                    if model.isLive {
                        await model.sampleOnce()
                    } else {
                        await model.refreshStatus()
                    }
                }
            }
            .padding(.horizontal, Theme.spacing32)
        }
    }

    // 保留一个隐形工具栏锚点，让 SwiftUI 真正保留 52pt 统一标题栏间距（交通灯内缩 19pt），同时隐藏系统玻璃底托。
    @ToolbarContentBuilder private var toolbarAnchor: some ToolbarContent {
        if #available(macOS 26.0, *) {
            ToolbarItem(placement: .navigation) {
                Color.clear
                    .frame(width: 1, height: 1)
                    .accessibilityHidden(true)
            }
            .sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: .navigation) {
                Color.clear
                    .frame(width: 1, height: 1)
                    .accessibilityHidden(true)
            }
        }
    }
}

/// 统一纯白浮起 Bento 容器：极淡半透明微边 + 大半径漫射轻影，支持悬停轻抬感并遵循减弱动态效果。
struct OverviewBentoCard<Content: View>: View {
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    let padding: CGFloat
    @ViewBuilder let content: () -> Content

    init(padding: CGFloat = Theme.spacing20, @ViewBuilder content: @escaping () -> Content) {
        self.padding = padding
        self.content = content
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous)

        content()
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(padding)
            .background(Theme.surface)
            .clipShape(shape)
            .overlay(
                shape.strokeBorder(
                    Theme.cardBorder(for: contrast, isHovered: isHovered),
                    lineWidth: Theme.hairlineWidth
                )
            )
            .shadow(
                color: isHovered ? Theme.cardShadowHover : Theme.cardShadow,
                radius: Theme.cardShadowRadius,
                x: 0,
                y: Theme.cardShadowY
            )
            .onHover { hovering in
                isHovered = hovering
            }
            .animation(reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration), value: isHovered)
    }
}

/// 位于存储主区与遥测卡片之间的紧凑状态提示条（内核不兼容 / 实时读数失败重试）。
private struct MiddleAlertStrip: View {
    @Environment(\.colorSchemeContrast) private var contrast

    let message: String
    let retryAction: (() -> Void)?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.radiusSurface, style: .continuous)

        HStack(spacing: Theme.spacing12) {
            Image(systemName: "exclamationmark.triangle")
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.danger)
                .accessibilityHidden(true)

            Text(message)
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.danger)
                .lineLimit(1)

            Spacer(minLength: Theme.spacing8)

            if let retryAction {
                Button("重试", action: retryAction)
                    .buttonStyle(GhostButtonStyle())
            }
        }
        .padding(.horizontal, Theme.spacing16)
        .padding(.vertical, Theme.spacing8)
        .background(Theme.danger.opacity(Theme.tintFillOpacity))
        .clipShape(shape)
        .overlay(
            shape.strokeBorder(
                Theme.danger.opacity(contrast == .increased ? 1 : Theme.bannerBorderOpacity),
                lineWidth: Theme.hairlineWidth
            )
        )
    }
}

/// 开放式存储主区：可用余量大数字 + 胶囊主按钮 + 20pt 槽位存储条 + 三项明细图例 + 扫描结果入口。
private struct StorageHeroZone: View {
    private static let legendDotSize: CGFloat = 8
    private static let pillRevealScale: CGFloat = 0.96

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isShowingResultsSheet = false

    let model: AppModel

    var body: some View {
        let disk = model.disk
        let statusError = model.statusError
        let lastScan = model.lastScan
        let scanPhase = model.scanPhase
        let isScanning = scanPhase == .scanning
        let scanDisabled = isScanning || model.engineIncompatibilityMessage != nil

        VStack(alignment: .leading, spacing: Theme.spacing12) {
            HStack(alignment: .center, spacing: Theme.spacing16) {
                heroHeadline(disk: disk, statusError: statusError)

                Spacer(minLength: Theme.spacing16)

                Button {
                    Task { await model.scan() }
                } label: {
                    HStack(spacing: Theme.spacing8) {
                        if isScanning {
                            ProgressView()
                                .controlSize(.small)
                                .tint(Theme.onAccent)
                        }
                        Text(isScanning ? "扫描中…" : "开始扫描")
                    }
                }
                .buttonStyle(
                    PrimaryButtonStyle(
                        isCapsule: true,
                        hasGlow: true,
                        horizontalPadding: Theme.spacing24,
                        verticalPadding: Theme.spacing12
                    )
                )
                .disabled(scanDisabled)
                .help("开始只读扫描 (⌘R)")
                .accessibilityLabel(isScanning ? "正在扫描" : "开始扫描")
            }

            CapacityGauge(disk: disk, isScanning: isScanning, hasReadError: statusError != nil)

            bottomSummaryRow(disk: disk, statusError: statusError, lastScan: lastScan, scanPhase: scanPhase)
        }
        .padding(.horizontal, Theme.spacing32)
        .padding(.top, Theme.spacing4)
        .padding(.bottom, Theme.spacing4)
        .animation(reduceMotion ? nil : Theme.gentleSpring, value: lastScan)
        .sheet(isPresented: $isShowingResultsSheet) {
            if let scan = model.lastScan {
                ScanResultsSheet(scan: scan)
            }
        }
    }

    @ViewBuilder
    private func heroHeadline(disk: DiskStat?, statusError: String?) -> some View {
        if let disk {
            let parts = DisplayFormat.byteParts(disk.importantAvailableBytes)
            let totalText = DisplayFormat.byteCount(disk.totalBytes)
            let availPct = DisplayFormat.percent(disk.availablePercent)
            HStack(alignment: .firstTextBaseline, spacing: Theme.spacing4) {
                Text(parts.value)
                    .font(Theme.fontHero)
                    .tracking(Theme.trackingHero)
                    .monospacedDigit()
                    .foregroundStyle(Theme.textPrimary)
                    .contentTransition(.numericText())
                    .animation(
                        reduceMotion ? nil : .easeOut(duration: Theme.numericTransitionDuration),
                        value: parts.value
                    )
                Text(parts.unit)
                    .font(Theme.fontTitle)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                Text("/ \(totalText) 可用（\(availPct)）")
                    .font(Theme.fontBody)
                    .foregroundStyle(Theme.textSecondary)
                    .monospacedDigit()
                    .padding(.leading, Theme.spacing4)
            }
        } else {
            HStack(alignment: .firstTextBaseline, spacing: Theme.spacing8) {
                Text(DisplayFormat.unavailable)
                    .font(Theme.fontHero)
                    .foregroundStyle(Theme.textPrimary)
                Text(statusError == nil ? "读取中…" : "读取失败")
                    .font(Theme.fontBody)
                    .foregroundStyle(
                        statusError == nil ? Theme.textTertiary(for: contrast) : Theme.danger
                    )
            }
        }
    }

    private func bottomSummaryRow(
        disk: DiskStat?,
        statusError: String?,
        lastScan: CompletedScan?,
        scanPhase: AppModel.ScanPhase
    ) -> some View {
        HStack(alignment: .center, spacing: Theme.spacing12) {
            legendGroup(disk: disk, statusError: statusError)
            Spacer(minLength: Theme.spacing12)
            scanSummarySide(lastScan: lastScan, scanPhase: scanPhase)
        }
        .lineLimit(1)
    }

    @ViewBuilder
    private func legendGroup(disk: DiskStat?, statusError: String?) -> some View {
        if let disk {
            HStack(spacing: Theme.spacing16) {
                legendItem(color: Theme.accent, title: "已用", value: DisplayFormat.byteCount(disk.usedBytes))
                legendItem(
                    color: Theme.tick,
                    title: "真可写",
                    value: DisplayFormat.byteCount(disk.availableBytes),
                    hasBorder: true
                )
                if disk.purgeableBytes > 0 {
                    legendItem(
                        color: Theme.purgeableTint,
                        title: "可清除",
                        value: DisplayFormat.byteCount(disk.purgeableBytes)
                    )
                }
            }
        } else {
            Text(statusError == nil ? "等待读数…" : "读取失败")
                .font(Theme.fontCaption)
                .foregroundStyle(statusError == nil ? Theme.textTertiary(for: contrast) : Theme.danger)
        }
    }

    private func legendItem(color: Color, title: String, value: String, hasBorder: Bool = false) -> some View {
        HStack(spacing: Theme.spacing4) {
            Circle()
                .fill(color)
                .overlay {
                    if hasBorder {
                        Circle().strokeBorder(Theme.textTertiary(for: contrast), lineWidth: Theme.hairlineWidth)
                    }
                }
                .frame(width: Self.legendDotSize, height: Self.legendDotSize)
            Text("\(title) \(value)")
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textSecondary)
                .monospacedDigit()
        }
    }

    @ViewBuilder
    private func scanSummarySide(lastScan: CompletedScan?, scanPhase: AppModel.ScanPhase) -> some View {
        if case .failed(let message) = scanPhase, model.engineIncompatibilityMessage == nil {
            HStack(spacing: Theme.spacing8) {
                Text("扫描失败：\(message)")
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.danger)
                Button("重试") {
                    Task { await model.scan() }
                }
                .buttonStyle(GhostButtonStyle())
            }
        } else if let plan = lastScan?.plan {
            let amount = DisplayFormat.byteCount(plan.reclaimableBytes)
            let selectedCount = DisplayFormat.groupedCount(UInt64(plan.selected.count))
            let prefix = plan.isLowerBound ? "可回收 至少约" : "可回收"
            let pillText = "\(prefix) \(amount) · 查看 \(selectedCount) 项 ›"

            Button {
                isShowingResultsSheet = true
            } label: {
                Text(pillText)
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.accent)
                    .monospacedDigit()
                    .padding(.horizontal, Theme.spacing12)
                    .padding(.vertical, Theme.spacing4)
                    .background(Theme.accentSubtle)
                    .clipShape(Capsule())
                    .overlay(
                        Capsule().strokeBorder(
                            Theme.accent.opacity(Theme.bannerBorderOpacity),
                            lineWidth: Theme.hairlineWidth
                        )
                    )
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help("仅统计上次扫描选中的候选目录，只读不删文件")
            .transition(reduceMotion ? .identity : .opacity.combined(with: .scale(scale: Self.pillRevealScale)))
        } else if scanPhase == .scanning {
            Text("扫描中…")
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textTertiary(for: contrast))
        }
    }
}
