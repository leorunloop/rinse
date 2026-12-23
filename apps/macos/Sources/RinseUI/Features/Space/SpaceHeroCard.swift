import AppKit
import RinseContract
import SwiftUI

/// 空间结果页左侧紧凑摘要头：已扫体积主角数字、单行精简副信息与轻量受限目录提示。
struct SpaceHeroCard: View {
    @Bindable var space: SpaceViewModel
    let isFullDiskAccess: Bool
    let onOpenFDAGuide: () -> Void

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        if let volume = space.snapshot?.volume {
            HStack(alignment: .bottom, spacing: Theme.spacing12) {
                summary(volume)
                Spacer(minLength: Theme.spacing8)
                if volume.inaccessibleDirCount > 0 {
                    restrictedBadge(count: volume.inaccessibleDirCount)
                }
            }
        } else {
            Text("正在准备容量摘要…")
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textTertiary(for: contrast))
        }
    }

    private func summary(_ volume: SpaceVolumeSummary) -> some View {
        let parts = DisplayFormat.byteParts(volume.scannedBytes)
        return VStack(alignment: .leading, spacing: Theme.spacing4) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.spacing4) {
                Text(parts.value)
                    .font(Theme.fontScanHero)
                    .tracking(Theme.trackingHero)
                    .foregroundStyle(Theme.textPrimary)
                    .monospacedDigit()
                Text(parts.unit)
                    .font(Theme.fontHeroUnit)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
            }
            Text(subtitleLine(volume))
                .font(Theme.fontMicro)
                .foregroundStyle(Theme.textTertiary(for: contrast))
                .monospacedDigit()
                .lineLimit(1)
        }
    }

    private func subtitleLine(_ volume: SpaceVolumeSummary) -> String {
        let countText =
            if space.mode == .directory {
                "\(space.scopeTitle) · \(DisplayFormat.groupedCount(UInt64(space.totalCount))) 项"
            } else {
                "\(space.scopeTitle) · \(DisplayFormat.groupedCount(UInt64(space.totalCount))) 个\(space.mode.title)"
            }
        guard volume.totalBytes > 0 else { return countText }
        return "\(countText) · 剩余 \(DisplayFormat.byteCount(volume.availableBytes))"
    }

    @ViewBuilder
    private func restrictedBadge(count: UInt64) -> some View {
        let formatted = DisplayFormat.groupedCount(count)
        let content = HStack(spacing: Theme.spacing4) {
            Image(systemName: "lock")
            Text("\(formatted) 受限")
                .monospacedDigit()
        }

        if !isFullDiskAccess {
            Button(action: onOpenFDAGuide) {
                content
            }
            .buttonStyle(
                TintedPillButtonStyle(
                    tint: Theme.caution,
                    background: Theme.caution.opacity(Theme.tintFillOpacity)
                )
            )
            .help("有 \(formatted) 个目录受权限限制，未计入扫描体积；点击前往系统设置授权")
            .accessibilityLabel("\(formatted) 个目录受权限限制，前往系统设置")
        } else {
            content
                .font(Theme.fontMicro)
                .foregroundStyle(Theme.caution)
                .padding(.horizontal, Theme.spacing8)
                .padding(.vertical, Theme.spacing4)
                .background(Theme.caution.opacity(Theme.tintFillOpacity), in: Capsule())
                .help("有 \(formatted) 个目录受系统保护，未计入扫描体积")
        }
    }
}

/// 选择扫描目录的原生面板。
enum SpaceDirectoryPicker {
    @MainActor
    static func choose() -> String? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "扫描此目录"
        panel.message = "选择要分析的目录"
        return panel.runModal() == .OK ? panel.url?.path : nil
    }
}
