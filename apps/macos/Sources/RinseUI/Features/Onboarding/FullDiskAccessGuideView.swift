import AppKit
import SwiftUI

/// 独立 FDA 引导：解释能力边界、系统授权步骤，并在回到 Rinse 时自动复检。
package struct FullDiskAccessGuideView: View {
    private static let basicCapabilities = [
        "常规应用缓存与日志",
        "下载项与普通目录透视",
        "常规空间与重复文件分析",
    ]
    private static let fullCapabilities = [
        "邮件、Safari、信息等受保护数据",
        "应用沙盒残留与完整空间归属",
        "更准确的缓存与可清理项识别",
    ]

    private let model: AppModel
    @Environment(\.colorSchemeContrast) private var contrast

    package init(model: AppModel) {
        self.model = model
    }

    package var body: some View {
        Group {
            if model.fullDiskAccess == .granted {
                grantedContent
            } else {
                guideContent
            }
        }
        .padding(Theme.spacing24)
        .frame(width: Theme.fdaGuideWidth)
        .background(Theme.background)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await model.refreshStatusForFDAGuideIfNeeded() }
        }
    }

    private var grantedContent: some View {
        VStack(alignment: .leading, spacing: Theme.spacing16) {
            Image(systemName: "checkmark.shield.fill")
                .font(Theme.fontTitle)
                .foregroundStyle(Theme.accent)
                .padding(Theme.spacing12)
                .background(Theme.accentSubtle, in: Circle())
                .accessibilityHidden(true)

            Text("完全磁盘访问已开启")
                .font(Theme.fontTitle)
                .foregroundStyle(Theme.textPrimary)

            Text("Rinse 现在可以完整读取受保护目录，空间归属与缓存识别会更准确。扫描仍为只读，移入废纸篓的清理仍可撤销。")
                .font(Theme.fontBody)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Spacer()
                Button("开始使用") { model.dismissFDAGuide(remember: false) }
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var guideContent: some View {
        VStack(alignment: .leading, spacing: Theme.spacing16) {
            header
            capabilityColumns
            steps
            footer
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: Theme.spacing12) {
            Image(systemName: "lock.shield")
                .font(Theme.fontTitle)
                .foregroundStyle(Theme.accent)
                .padding(Theme.spacing12)
                .background(
                    Theme.accentSubtle,
                    in: RoundedRectangle(cornerRadius: Theme.radiusSurface, style: .continuous)
                )
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: Theme.spacing4) {
                Text("开启完全磁盘访问")
                    .font(Theme.fontTitle)
                    .foregroundStyle(Theme.textPrimary)
                Text("只读扫描 · 移入废纸篓可撤销 · 零网络上传")
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
    }

    private var capabilityColumns: some View {
        HStack(alignment: .top, spacing: Theme.spacing12) {
            capabilityCard(
                title: "基础模式（当前可用）",
                items: Self.basicCapabilities,
                symbol: "checkmark",
                tint: Theme.textTertiary,
                isHighlighted: false
            )
            capabilityCard(
                title: "完整模式（开启后解锁）",
                items: Self.fullCapabilities,
                symbol: "checkmark.circle.fill",
                tint: Theme.accent,
                isHighlighted: true
            )
        }
    }

    private func capabilityCard(
        title: String,
        items: [String],
        symbol: String,
        tint: Color,
        isHighlighted: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: Theme.spacing8) {
            Text(title)
                .font(Theme.fontCardTitle)
                .foregroundStyle(isHighlighted ? Theme.accent : Theme.textPrimary)
            ForEach(items, id: \.self) { item in
                HStack(alignment: .firstTextBaseline, spacing: Theme.spacing6) {
                    Image(systemName: symbol)
                        .font(Theme.fontMicro)
                        .foregroundStyle(tint)
                        .accessibilityHidden(true)
                    Text(item)
                        .font(Theme.fontCaption)
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.spacing12)
        .background(
            Theme.surface,
            in: RoundedRectangle(cornerRadius: Theme.radiusSurface, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.radiusSurface, style: .continuous)
                .strokeBorder(
                    isHighlighted
                        ? Theme.accent.opacity(Theme.tintBorderOpacity)
                        : Theme.cardBorder(for: contrast, isHovered: false),
                    lineWidth: Theme.hairlineWidth
                )
        )
    }

    private var steps: some View {
        VStack(alignment: .leading, spacing: Theme.spacing8) {
            Text("三步开启")
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textTertiary)
            stepRow(
                symbol: "1.circle.fill",
                text: "点击「打开系统设置」，进入「隐私与安全性 → 完全磁盘访问权限」。"
            )
            stepRow(
                symbol: "2.circle.fill",
                text: "点按「+」将 Rinse 添加到列表，并打开右侧开关。"
            )
            stepRow(
                symbol: "3.circle.fill",
                text: "开启开关时 macOS 可能会提示退出并重新打开 Rinse，按系统提示确认即可；返回本页后会自动复检授权状态。"
            )
        }
        .padding(Theme.spacing12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Theme.surfaceSubtle,
            in: RoundedRectangle(cornerRadius: Theme.radiusSurface, style: .continuous)
        )
    }

    private func stepRow(symbol: String, text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.spacing8) {
            Image(systemName: symbol)
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.accent)
                .accessibilityHidden(true)
            Text(text)
                .font(Theme.fontBody)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var footer: some View {
        HStack(spacing: Theme.spacing8) {
            Button("暂不开启，继续使用") { model.dismissFDAGuide(remember: true) }
                .buttonStyle(TextButtonStyle())
            Spacer()
            Button("在 Finder 中显示 Rinse.app") { model.revealRinseInFinder() }
                .buttonStyle(SecondaryButtonStyle())
            Button("打开系统设置") { model.openFullDiskAccessSettings() }
                .buttonStyle(PrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
        }
    }
}
