import AppKit
import RinseContract
import SwiftUI

/// 卸载右栏：一张完整陶瓷浮卡，自上而下为 Hero 摘要、发丝线清单与内嵌操作栏。
struct UninstallDetailView: View {
    let model: UninstallModel
    let onRequestIntent: (UninstallIntent) -> Void

    @Environment(\.colorSchemeContrast) private var contrast
    private static let heroIconSize: CGFloat = 48

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous)
        return VStack(spacing: 0) {
            content
            if let plan = model.plan, !model.isBusy {
                actionBar(plan)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Theme.surface)
        .clipShape(shape)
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

    @ViewBuilder private var content: some View {
        switch model.scanPhase {
        case .idle:
            guideState
        case .scanning:
            scanningState
        case .failed(let message):
            failedState(message)
        case .done(let plan):
            planContent(plan)
        }
    }

    private var guideState: some View {
        CenteredMessage(
            title: "从左侧选择应用",
            detail: "或直接拖入任意 .app 包，Rinse 会扫描应用本体与全部关联文件。"
        ) {
            Image(systemName: "square.and.arrow.down")
                .font(Theme.fontMessageIcon)
                .foregroundStyle(Theme.accent)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var scanningState: some View {
        VStack(spacing: Theme.spacing12) {
            ProgressView()
                .controlSize(.small)
            Text("正在扫描应用及其关联文件…")
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textSecondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func failedState(_ message: String) -> some View {
        CenteredMessage(
            title: "扫描失败",
            detail: message
        ) {
            Image(systemName: "exclamationmark.triangle")
                .font(Theme.fontMessageIcon)
                .foregroundStyle(Theme.danger)
                .accessibilityHidden(true)
        } accessory: {
            Button("重试") {
                Task { await model.scanSelectedApp() }
            }
            .buttonStyle(CapsuleSecondaryButtonStyle())
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func planContent(_ plan: UninstallPlanReport) -> some View {
        ScrollView {
            VStack(spacing: 0) {
                hero(plan)
                UninstallGroupList(model: model, plan: plan)
            }
        }
        .id(plan.app.id)
        .scrollIndicators(.never)
    }

    private func hero(_ plan: UninstallPlanReport) -> some View {
        let associationBytes = plan.items
            .filter { $0.category != .appBundle }
            .reduce(UInt64(0)) { $0 + $1.bytes }
        let totalBytes = plan.app.bundleBytes + associationBytes
        return VStack(spacing: 0) {
            HStack(alignment: .center, spacing: Theme.spacing16) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: plan.app.path))
                    .resizable()
                    .scaledToFit()
                    .frame(width: Self.heroIconSize, height: Self.heroIconSize)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous))
                VStack(alignment: .leading, spacing: Theme.spacing4) {
                    HStack(spacing: Theme.spacing6) {
                        Text(plan.app.name)
                            .font(Theme.fontTitle)
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(1)
                        if let badge = plan.app.source.uninstallBadge {
                            Text(badge)
                                .font(Theme.fontMicro)
                                .foregroundStyle(Theme.accent)
                                .padding(.horizontal, Theme.spacing4)
                                .padding(.vertical, Theme.spacing2)
                                .background(Theme.accentSubtle, in: Capsule())
                        }
                    }
                    Text(plan.app.bundleID)
                        .font(Theme.fontCaptionMono)
                        .foregroundStyle(Theme.textTertiary(for: contrast))
                        .textSelection(.enabled)
                        .lineLimit(1)
                }
                Spacer(minLength: Theme.spacing8)
                VStack(alignment: .trailing, spacing: Theme.spacing2) {
                    Text(UninstallFormat.byteCount(totalBytes))
                        .font(Theme.fontMetric)
                        .foregroundStyle(Theme.textPrimary)
                        .monospacedDigit()
                    Text(
                        "本体 \(UninstallFormat.byteCount(plan.app.bundleBytes)) · 关联 \(UninstallFormat.byteCount(associationBytes))"
                    )
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                    .lineLimit(1)
                }
            }
            .padding(.horizontal, Theme.spacing20)
            .padding(.vertical, Theme.spacing16)

            if !statusItems(plan).isEmpty {
                statusStrip(statusItems(plan))
                    .padding(.horizontal, Theme.spacing20)
                    .padding(.bottom, Theme.spacing12)
            }

            Hairline(color: Theme.borderSubtle)
        }
    }

    private func statusItems(_ plan: UninstallPlanReport) -> [(icon: String, text: String)] {
        var items: [(String, String)] = []
        if !plan.runningProcesses.isEmpty {
            items.append(
                (
                    "bolt.horizontal",
                    "正在运行：\(plan.runningProcesses.map(\.name).joined(separator: "、"))；卸载前将请求退出。"
                )
            )
        }
        if case .homebrewCask = plan.app.source {
            items.append(("shippingbox", "由 Homebrew Cask 管理；卸载后不会自动执行 brew uninstall。"))
        }
        if plan.app.hasOfficialUninstaller {
            items.append(("wand.and.stars", "检测到官方卸载器；Rinse 将按扫描清单逐项移入废纸篓。"))
        }
        if plan.app.hasSystemExtension {
            items.append(("puzzlepiece.extension", "包含系统扩展，可能需要重新启动相关应用。"))
        }
        items.append(contentsOf: plan.notes.map { ("info.circle", $0) })
        return items
    }

    private func statusStrip(_ items: [(icon: String, text: String)]) -> some View {
        VStack(alignment: .leading, spacing: Theme.spacing4) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                HStack(alignment: .top, spacing: Theme.spacing6) {
                    Image(systemName: item.icon)
                        .font(Theme.fontInlineIcon)
                        .foregroundStyle(Theme.textTertiary(for: contrast))
                    Text(item.text)
                        .font(Theme.fontCaption)
                        .foregroundStyle(Theme.textSecondary)
                }
            }
        }
        .padding(Theme.spacing12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surfaceSubtle, in: RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous))
    }

    private func actionBar(_ plan: UninstallPlanReport) -> some View {
        let selectedCount = model.items(for: .fullUninstall).count
        return VStack(spacing: 0) {
            Hairline(color: Theme.borderSubtle)
            HStack(spacing: Theme.spacing12) {
                Text("已选 \(selectedCount) 项 · 约 \(UninstallFormat.byteCount(model.bytes(for: .fullUninstall)))")
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textSecondary)
                    .monospacedDigit()
                Spacer()
                Button("彻底卸载") {
                    onRequestIntent(.fullUninstall)
                }
                .buttonStyle(PrimaryButtonStyle(isCapsule: true, hasGlow: true))
                .disabled(model.checkedItems.isEmpty || model.isBusy)
            }
            .padding(.horizontal, Theme.spacing20)
            .padding(.vertical, Theme.spacing12)
            .background(Theme.surfaceSubtle)
        }
    }
}
