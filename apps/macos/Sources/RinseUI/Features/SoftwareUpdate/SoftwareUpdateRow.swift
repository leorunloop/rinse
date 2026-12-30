import AppKit
import RinseContract
import SwiftUI

/// 可更新条目：版本号、来源徽章与按执行状态变化的动作区。
struct SoftwareUpdateCandidateRow: View {
    let item: SoftwareUpdateItem
    var stageLabel: String? = nil
    let onUpgrade: () -> Void
    let onSkip: () -> Void

    @Environment(\.colorSchemeContrast) private var contrast
    @State private var showsReleaseNotes = false

    private var versionLabel: String {
        "\(item.currentVersion) → \(item.targetVersion)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spacing6) {
            HStack(spacing: Theme.spacing12) {
                appIcon
                VStack(alignment: .leading, spacing: Theme.spacing2) {
                    HStack(spacing: Theme.spacing8) {
                        Text(item.app.name)
                            .font(Theme.fontBodyMedium)
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(1)
                        StatusBadge(
                            title: item.source.label,
                            foreground: Theme.textSecondary,
                            background: Theme.surfaceSubtle
                        )
                    }
                    Text(versionLabel)
                        .font(Theme.fontCaptionMono)
                        .foregroundStyle(Theme.textSecondary)
                        .monospacedDigit()
                        .lineLimit(1)
                }
                Spacer(minLength: Theme.spacing8)
                actions
            }
            failureDetail
        }
        .padding(.vertical, Theme.spacing4)
        .contextMenu {
            if item.actionState != .updated {
                Button("跳过此版本", action: onSkip)
            }
        }
    }

    private var appIcon: some View {
        FileIconView(path: item.app.path, size: Theme.spacing32)
            .overlay {
                if item.actionState == .updating {
                    IconProgressOverlay()
                }
            }
    }

    @ViewBuilder private var actions: some View {
        switch item.actionState {
        case .idle:
            if item.source.isHomebrew {
                Button("更新", action: onUpgrade)
                    .buttonStyle(SecondaryButtonStyle())
            } else {
                sparkleActions
            }
        case .queued:
            Text("排队中")
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textSecondary)
        case .updating:
            Text(stageLabel ?? "更新中…")
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textSecondary)
        case .updated:
            StatusBadge(
                title: "已更新",
                foreground: Theme.accent,
                background: Theme.accent.opacity(Theme.tintFillOpacity)
            )
        case .failed:
            Button("重试", action: onUpgrade)
                .buttonStyle(SecondaryButtonStyle())
        }
    }

    /// Sparkle 条目没有统一的一键升级，只能引导用户下载或打开应用内更新。
    @ViewBuilder private var sparkleActions: some View {
        HStack(spacing: Theme.spacing8) {
            if item.releaseNotesSummary != nil {
                Button("更新日志") { showsReleaseNotes.toggle() }
                    .buttonStyle(TextButtonStyle())
                    .popover(isPresented: $showsReleaseNotes, arrowEdge: .bottom) {
                        releaseNotesPopover
                    }
            } else if let url = item.releaseNotesURL {
                Button("更新日志") { NSWorkspace.shared.open(url) }
                    .buttonStyle(TextButtonStyle())
            }
            if let url = item.downloadURL {
                Button("下载") { NSWorkspace.shared.open(url) }
                    .buttonStyle(SecondaryButtonStyle())
            }
            Button("打开应用") { NSWorkspace.shared.open(URL(fileURLWithPath: item.app.path)) }
                .buttonStyle(SecondaryButtonStyle())
        }
    }

    private var releaseNotesPopover: some View {
        VStack(alignment: .leading, spacing: Theme.spacing8) {
            Text("\(item.app.name) \(item.targetVersion) 更新日志")
                .font(Theme.fontCardTitle)
                .foregroundStyle(Theme.textPrimary)
            if let summary = item.releaseNotesSummary {
                ScrollView {
                    Text(summary)
                        .font(Theme.fontCaption)
                        .foregroundStyle(Theme.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxHeight: 280)
            }
            if let url = item.releaseNotesURL {
                Button("在浏览器查看") { NSWorkspace.shared.open(url) }
                    .buttonStyle(TextButtonStyle())
            }
        }
        .frame(width: 320, alignment: .leading)
        .padding(Theme.spacing16)
    }

    @ViewBuilder private var failureDetail: some View {
        if case .failed(let message, let manualCommand) = item.actionState {
            VStack(alignment: .leading, spacing: Theme.spacing4) {
                Text(message)
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.caution)
                    .fixedSize(horizontal: false, vertical: true)
                if let manualCommand {
                    HStack(spacing: Theme.spacing8) {
                        Text(manualCommand)
                            .font(Theme.fontMicroMono)
                            .foregroundStyle(Theme.textSecondary)
                            .textSelection(.enabled)
                            .lineLimit(2)
                        Spacer(minLength: Theme.spacing8)
                        Button("复制命令") { Clipboard.copy(manualCommand) }
                            .buttonStyle(TextButtonStyle())
                    }
                }
            }
            .padding(.leading, Theme.spacing32 + Theme.spacing12)
        }
    }
}

/// 已是最新、App Store 与应用内更新分组使用的紧凑行。
struct SoftwareUpdateCompactRow: View {
    let app: InstalledApp

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        HStack(spacing: Theme.spacing12) {
            FileIconView(path: app.path, size: Theme.spacing24)
            Text(app.name)
                .font(Theme.fontBody)
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
            Spacer(minLength: Theme.spacing8)
            Text(app.version)
                .font(Theme.fontCaptionMono)
                .foregroundStyle(Theme.textTertiary(for: contrast))
                .monospacedDigit()
                .lineLimit(1)
        }
    }
}

/// 正在更新时的图标圆角遮罩 + 平滑旋转细圆环，不增加行高也不伪造百分比。
private struct IconProgressOverlay: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isSpinning = false

    private static let ringSize: CGFloat = 16
    private static let lineWidth: CGFloat = 2
    private static let maskOpacity = 0.38

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous)
        ZStack {
            shape.fill(Color.black.opacity(Self.maskOpacity))
            Circle()
                .stroke(Color.white.opacity(0.28), lineWidth: Self.lineWidth)
                .frame(width: Self.ringSize, height: Self.ringSize)
            Circle()
                .trim(from: 0, to: 0.65)
                .stroke(Color.white, style: StrokeStyle(lineWidth: Self.lineWidth, lineCap: .round))
                .frame(width: Self.ringSize, height: Self.ringSize)
                .rotationEffect(.degrees(isSpinning ? 360 : 0))
        }
        .accessibilityHidden(true)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) {
                isSpinning = true
            }
        }
    }
}
