import RinseContract
import SwiftUI

/// 卸载二次确认：明确意图、运行中进程、弱关联与提权提示，并诚实说明可撤销。
struct UninstallConfirmSheet: View {
    let model: UninstallModel
    let plan: UninstallPlanReport
    let intent: UninstallIntent
    @Binding var isPresented: Bool
    @Binding var forceQuitProcesses: Bool
    let onConfirm: () -> Void

    private static let sheetWidth: CGFloat = 520

    private var selected: [UninstallItem] { model.items(for: intent) }
    private var weakItems: [UninstallItem] { selected.filter { $0.confidence == .heuristic } }
    private var adminItems: [UninstallItem] { selected.filter(\.requiresAdmin) }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spacing16) {
            Text(title)
                .font(Theme.fontTitle)
                .foregroundStyle(Theme.textPrimary)
            summary
            if !plan.runningProcesses.isEmpty {
                processSection
            }
            if !weakItems.isEmpty {
                warningBlock(
                    icon: "exclamationmark.triangle.fill",
                    title: "包含 \(weakItems.count) 项弱关联",
                    detail: "这些条目按应用名或厂商推断，建议逐项核对路径后再继续。"
                )
            }
            if !adminItems.isEmpty {
                warningBlock(
                    icon: "lock.fill",
                    title: "包含 \(adminItems.count) 项系统域条目",
                    detail: "确认后将弹出一次系统管理员密码 / Touch ID 授权；整批只弹一次。"
                )
            }
            Text("所有文件将移入系统废纸篓，不会永久删除；完成后可一键撤销。")
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textSecondary)
            Divider().overlay(Theme.borderSubtle)
            actions
        }
        .padding(Theme.spacing24)
        .frame(width: Self.sheetWidth)
        .background(Theme.surface)
    }

    private var title: String {
        switch intent {
        case .fullUninstall:
            "彻底卸载「\(plan.app.name)」？"
        case .resetDataOnly:
            "重置「\(plan.app.name)」数据？（保留应用本体）"
        case .orphanCleanup:
            "清理选中的孤立残留？"
        }
    }

    private var summary: some View {
        HStack(spacing: Theme.spacing12) {
            Text("\(selected.count) 项")
                .font(Theme.fontBodyMedium)
                .foregroundStyle(Theme.textPrimary)
            Text(UninstallFormat.byteCount(model.bytes(for: intent)))
                .font(Theme.fontCaptionMono)
                .foregroundStyle(Theme.textSecondary)
                .monospacedDigit()
            Spacer()
            if intent == .resetDataOnly {
                Text("保留 .app 本体")
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.accent)
            }
        }
        .padding(Theme.spacing12)
        .background(Theme.surfaceSubtle, in: RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous))
    }

    private var processSection: some View {
        VStack(alignment: .leading, spacing: Theme.spacing6) {
            Text("卸载前将自动退出以下进程")
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textPrimary)
            Text(plan.runningProcesses.map(\.name).joined(separator: "、"))
                .font(Theme.fontMicro)
                .foregroundStyle(Theme.textSecondary)
            Toggle("超时未响应时强制退出", isOn: $forceQuitProcesses)
                .font(Theme.fontMicro)
                .toggleStyle(.checkbox)
        }
        .padding(Theme.spacing12)
        .background(Theme.surfaceSubtle, in: RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous))
    }

    private func warningBlock(icon: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: Theme.spacing8) {
            Image(systemName: icon)
                .font(Theme.fontInlineIcon)
                .foregroundStyle(Theme.caution)
            VStack(alignment: .leading, spacing: Theme.spacing2) {
                Text(title)
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.caution)
                Text(detail)
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .padding(Theme.spacing12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Theme.caution.opacity(Theme.tintFillOpacity),
            in: RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous)
                .strokeBorder(Theme.caution.opacity(Theme.tintBorderOpacity), lineWidth: Theme.hairlineWidth)
        }
    }

    private var actions: some View {
        HStack(spacing: Theme.spacing12) {
            Spacer()
            Button("取消") { isPresented = false }
                .buttonStyle(GhostButtonStyle())
                .keyboardShortcut(.cancelAction)
            Button(intent == .fullUninstall ? "确认彻底卸载" : "确认仅重置数据") {
                isPresented = false
                onConfirm()
            }
            .buttonStyle(PrimaryButtonStyle(isCapsule: true, hasGlow: true))
            .disabled(selected.isEmpty)
        }
    }
}
