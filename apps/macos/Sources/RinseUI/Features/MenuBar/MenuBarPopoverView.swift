import RinseContract
import SwiftUI

/// 菜单栏弹窗：单次只读摘录，不参与主窗口的 1 Hz 采样。
package struct MenuBarPopoverView: View {
    private let model: AppModel
    private let onActivateMainWindow: () -> Void
    private let onOpenSettings: () -> Void
    private let onQuit: () -> Void

    @Environment(\.colorSchemeContrast) private var contrast

    package init(
        model: AppModel,
        onActivateMainWindow: @escaping () -> Void,
        onOpenSettings: @escaping () -> Void,
        onQuit: @escaping () -> Void
    ) {
        self.model = model
        self.onActivateMainWindow = onActivateMainWindow
        self.onOpenSettings = onOpenSettings
        self.onQuit = onQuit
    }

    package var body: some View {
        VStack(alignment: .leading, spacing: Theme.spacing12) {
            header
            healthRow
            if let plan = model.actionablePendingPlan {
                pendingBar(plan)
            }
            quickActions
            Divider()
                .overlay(Theme.border(for: contrast))
            systemActions
        }
        .padding(Theme.spacing16)
        .frame(width: Theme.menuBarPopoverWidth)
        .background(Theme.background)
        .task {
            await model.refreshStatus()
            await model.refreshPendingPlan()
        }
    }

    private var header: some View {
        HStack(spacing: Theme.spacing8) {
            Image(systemName: "drop.circle.fill")
                .font(Theme.fontCardIcon)
                .foregroundStyle(Theme.accent)
                .accessibilityHidden(true)
            BrandWordmark(font: Theme.fontCaption)
            Spacer()
            if model.fullDiskAccess == .denied {
                Button("权限受限") {
                    onActivateMainWindow()
                    model.presentFDAGuide()
                }
                .buttonStyle(
                    TintedPillButtonStyle(
                        tint: Theme.caution,
                        background: Theme.caution.opacity(Theme.tintFillOpacity)
                    )
                )
            }
        }
    }

    private var healthRow: some View {
        HStack(spacing: Theme.spacing8) {
            metricCard(
                title: "磁盘可用",
                value: diskAvailableText,
                detail: diskPercentText,
                tint: Theme.textPrimary
            )
            metricCard(
                title: "内存压力",
                value: memoryPressureText,
                detail: memoryUsedText,
                tint: memoryPressureTint
            )
        }
    }

    private func metricCard(
        title: String,
        value: String,
        detail: String,
        tint: Color
    ) -> some View {
        VStack(alignment: .leading, spacing: Theme.spacing4) {
            Text(title)
                .font(Theme.fontMicro)
                .foregroundStyle(Theme.textTertiary(for: contrast))
            Text(value)
                .font(Theme.fontCardTitle)
                .foregroundStyle(tint)
                .lineLimit(1)
            Text(detail)
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.spacing12)
        .cardChrome(cornerRadius: Theme.radiusSurface, showsShadow: false)
    }

    private func pendingBar(_ plan: PendingPlanSnapshot) -> some View {
        HStack(spacing: Theme.spacing8) {
            Image(systemName: "clock.badge.exclamationmark")
                .font(Theme.fontBody)
                .foregroundStyle(Theme.accent)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Theme.spacing2) {
                Text("待处理定时扫描")
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textPrimary)
                Text("约 \(DisplayFormat.byteCount(plan.reclaimableBytes)) · \(plan.itemCount) 项")
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
            }
            Spacer(minLength: Theme.spacing4)
            Button("去查看") {
                onActivateMainWindow()
                Task { await model.reviewPendingPlan() }
            }
            .buttonStyle(TextButtonStyle(tint: Theme.accent))
        }
        .padding(.horizontal, Theme.spacing12)
        .padding(.vertical, Theme.spacing8)
        .background(
            Theme.accentSubtle,
            in: RoundedRectangle(cornerRadius: Theme.radiusSurface, style: .continuous)
        )
    }

    private var quickActions: some View {
        VStack(spacing: Theme.spacing8) {
            MenuBarActionButton(symbol: "macwindow", title: "打开 Rinse", tint: Theme.textSecondary) {
                onActivateMainWindow()
            }
            MenuBarActionButton(symbol: "magnifyingglass", title: "开始只读扫描", tint: Theme.accent) {
                onActivateMainWindow()
                Task { await model.startOrOpenScan() }
            }
            MenuBarActionButton(symbol: "memorychip", title: "释放内存", tint: Theme.accent) {
                onActivateMainWindow()
                model.openMemoryDrain()
            }
        }
    }

    private var systemActions: some View {
        HStack(spacing: Theme.spacing8) {
            Button("设置…") { onOpenSettings() }
                .buttonStyle(TextButtonStyle())
            Spacer()
            Button("退出 Rinse") { onQuit() }
                .buttonStyle(TextButtonStyle())
        }
    }

    private var diskAvailableText: String {
        guard let disk = model.disk else { return "读取中…" }
        return DisplayFormat.byteCount(disk.importantAvailableBytes)
    }

    private var diskPercentText: String {
        guard let disk = model.disk else { return "单次只读读取" }
        return "可用 \(DisplayFormat.percent(disk.availablePercent))"
    }

    private var memoryPressureText: String {
        guard let memory = model.memory else { return "读取中…" }
        return memory.pressure.label
    }

    private var memoryUsedText: String {
        guard let memory = model.memory else { return "单次只读读取" }
        return "已用 \(DisplayFormat.percent(memory.usedPercent))"
    }

    private var memoryPressureTint: Color {
        switch model.memory?.pressure {
        case .normal: Theme.safe
        case .warning: Theme.caution
        case .critical: Theme.danger
        case .unknown, .none: Theme.textPrimary
        }
    }
}

/// 菜单栏弹窗中的高频动作行：图标、标题与安静的右箭头在同一基线上，具备悬停与按压反馈。
private struct MenuBarActionButton: View {
    let symbol: String
    let title: String
    let tint: Color
    let action: () -> Void

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.spacing8) {
                Image(systemName: symbol)
                    .font(Theme.fontBody)
                    .foregroundStyle(tint)
                    .frame(width: Theme.spacing20)
                    .accessibilityHidden(true)
                Text(title)
                    .font(Theme.fontBodyMedium)
                    .foregroundStyle(Theme.textPrimary)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(Theme.fontMicro)
                    .foregroundStyle(
                        isHovered ? Theme.textSecondary : Theme.textTertiary(for: contrast)
                    )
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, Theme.spacing12)
            .frame(maxWidth: .infinity, minHeight: Theme.buttonHeight, alignment: .leading)
            .background(
                isHovered ? Theme.surfaceSubtle : Theme.surface,
                in: RoundedRectangle(cornerRadius: Theme.radiusSurface, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.radiusSurface, style: .continuous)
                    .strokeBorder(
                        Theme.cardBorder(for: contrast, isHovered: isHovered),
                        lineWidth: Theme.hairlineWidth
                    )
            )
            .contentShape(
                RoundedRectangle(cornerRadius: Theme.radiusSurface, style: .continuous)
            )
        }
        .buttonStyle(PressedOpacityButtonStyle())
        .animation(reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration), value: isHovered)
        .onReliableHover { isHovered = $0 }
    }
}
