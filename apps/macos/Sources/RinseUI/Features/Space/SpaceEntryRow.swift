import AppKit
import RinseContract
import SwiftUI

/// 空间列表的一行：底层占比条、真实图标、语义标签、物理体积与目录下钻。
struct SpaceEntryRow: View {
    let entry: SpaceEntry
    let isSelected: Bool
    let isStaged: Bool
    let canStage: Bool
    let onSelect: () -> Void
    let onToggleStage: () -> Void
    let onOpen: () -> Void
    let onPreview: () -> Void
    let onReveal: () -> Void
    let onCopyPath: () -> Void
    /// 把当前路径加入全局排除列表。
    let onExclude: () -> Void
    let onGuide: (SpaceGuideTarget) -> Void

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    private static let iconSize: CGFloat = 24
    private static let shareBarHeight: CGFloat = 3
    private static let guideWidth: CGFloat = 68

    var body: some View {
        ZStack(alignment: .leading) {
            rowBackground
            HStack(spacing: Theme.spacing12) {
                stageButton
                Button(action: onSelect) {
                    content
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, Theme.spacing16)
            .frame(
                maxWidth: .infinity,
                minHeight: Theme.spacing32 + Theme.spacing16,
                maxHeight: Theme.spacing32 + Theme.spacing16,
                alignment: .leading
            )
        }
        .simultaneousGesture(
            TapGesture(count: 2).onEnded {
                if entry.kind == .dir {
                    onOpen()
                } else {
                    onPreview()
                }
            }
        )
        .onHover { hovering in
            isHovered = hovering
        }
        .contextMenu {
            Button("快速查看", action: onPreview)
            Button("在 Finder 中显示", action: onReveal)
            Button("复制完整路径", action: onCopyPath)
            Button("加入排除列表", action: onExclude)
            if let guide = entry.guide, guide != .unknown {
                Divider()
                Button(guideTitle(guide)) {
                    onGuide(guide)
                }
            }
        }
    }

    private var rowBackground: some View {
        Group {
            if isSelected {
                Theme.surfaceRaised
            } else if isHovered {
                Theme.surfaceSubtle
            } else {
                Color.clear
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration), value: isHovered)
        .overlay(alignment: .bottomLeading) {
            Rectangle()
                .fill(Theme.accent.opacity(Theme.spaceRowShareOpacity))
                .frame(height: Self.shareBarHeight)
                .scaleEffect(
                    x: max(0, min(1, entry.shareRatio)),
                    y: 1,
                    anchor: .leading
                )
        }
    }

    private var content: some View {
        HStack(spacing: Theme.spacing12) {
            Image(nsImage: SpaceIconCache.icon(for: entry.path))
                .resizable()
                .scaledToFit()
                .frame(width: Self.iconSize, height: Self.iconSize)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: Theme.spacing2) {
                HStack(spacing: Theme.spacing6) {
                    Text(entry.name)
                        .font(Theme.fontBodyMedium)
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    ForEach(entry.tags.displayLabels, id: \.self) { label in
                        SpaceTagChip(label: label)
                    }
                }

                Text(subtitle)
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                    .lineLimit(1)
            }

            Spacer(minLength: Theme.spacing8)

            Text(DisplayFormat.byteCount(entry.allocBytes))
                .font(Theme.fontTableNumber)
                .foregroundStyle(Theme.textPrimary)
                .monospacedDigit()
                .frame(minWidth: Self.guideWidth, alignment: .trailing)

            if let guide = entry.guide, guide != .unknown {
                Button(guideTitle(guide)) {
                    onGuide(guide)
                }
                .font(Theme.fontMicro)
                .foregroundStyle(Theme.accent)
                .buttonStyle(.plain)
                .help("前往\(guide == .clean ? "清理" : "卸载")页")
            }

            Group {
                if entry.kind == .dir {
                    Image(systemName: "chevron.right")
                        .font(Theme.fontMicro)
                        .foregroundStyle(Theme.textTertiary(for: contrast))
                } else {
                    Color.clear
                        .frame(width: Theme.spacing8, height: Theme.spacing8)
                }
            }
            .frame(width: Theme.spacing8)
            .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
    }

    private var stageButton: some View {
        Button(action: onToggleStage) {
            Image(systemName: isStaged ? "checkmark.square.fill" : "square")
                .font(Theme.fontBody)
                .foregroundStyle(
                    canStage
                        ? (isStaged ? Theme.accent : Theme.textTertiary(for: contrast))
                        : Theme.textTertiary(for: contrast)
                )
                .opacity(canStage ? 1 : Theme.disabledOpacity)
                .frame(width: Theme.spacing20, height: Theme.spacing20)
        }
        .buttonStyle(.plain)
        .disabled(!canStage)
        .help(stageHelp)
        .accessibilityLabel(isStaged ? "取消暂存" : "暂存移入废纸篓")
    }

    private var subtitle: String {
        if entry.kind == .dir {
            return "\(DisplayFormat.groupedCount(UInt64(entry.itemCount))) 项"
        }
        if entry.tags.contains(.dataless) {
            return "仅在云端 · \(shortPath)"
        }
        return "\(modifiedAge) · \(shortPath)"
    }

    private var modifiedAge: String {
        guard entry.modifiedUnix > 0 else { return "时间未知" }
        let now = UInt64(Date().timeIntervalSince1970)
        let days = entry.modifiedUnix < now ? (now - entry.modifiedUnix) / 86_400 : 0
        return DisplayFormat.age(days: days)
    }

    private var shortPath: String {
        let components = entry.path.split(separator: "/")
        guard components.count > 2 else { return entry.path }
        return components.suffix(2).joined(separator: "/")
    }

    private func guideTitle(_ target: SpaceGuideTarget) -> String {
        target == .clean ? "前往清理" : "前往卸载"
    }

    private var stageHelp: String {
        if entry.protected {
            return entry.protectedReason ?? "受保护项目不可清理"
        }
        if entry.tags.contains(.dataless) {
            return "仅在云端，不占本地空间"
        }
        return isStaged ? "已暂存，移入废纸篓后可撤销" : "暂存，移入废纸篓后可撤销"
    }
}

/// 行内语义标签的轻量胶囊。
private struct SpaceTagChip: View {
    let label: String

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        Text(label)
            .font(Theme.fontMicro)
            .foregroundStyle(Theme.textTertiary(for: contrast))
            .padding(.horizontal, Theme.spacing4)
            .padding(.vertical, Theme.spacing2)
            .background(Theme.surfaceSubtle, in: Capsule())
            .fixedSize()
    }
}

/// 真实文件图标缓存；目录很多时避免每帧询问 Finder 图标服务。
@MainActor
enum SpaceIconCache {
    private static let cache = NSCache<NSString, NSImage>()

    static func icon(for path: String) -> NSImage {
        let key = path as NSString
        if let image = cache.object(forKey: key) { return image }
        let image = NSWorkspace.shared.icon(forFile: path)
        cache.setObject(image, forKey: key)
        return image
    }
}

extension SpaceTagFlags {
    /// 列表行展示的语义标签，按固定顺序排列。
    var displayLabels: [String] {
        var labels: [String] = []
        if contains(.buildArtifact) { labels.append("构建产物") }
        if contains(.installerArchive) { labels.append("安装包与归档") }
        if contains(.mediaProject) { labels.append("媒体与工程") }
        if contains(.modelImage) { labels.append("模型与镜像") }
        if contains(.dataless) { labels.append("仅在云端") }
        if contains(.protected) { labels.append("受保护") }
        return labels
    }
}
