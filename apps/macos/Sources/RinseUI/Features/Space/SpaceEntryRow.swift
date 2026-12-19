import AppKit
import RinseContract
import SwiftUI

/// 空间列表的一行：悬浮/选中显现的圆形暂存框、真实图标、名称与副标题、占比微条与等宽数字体积。
struct SpaceEntryRow: View {
    let entry: SpaceEntry
    /// 列表内可视化比例条宽度比例（目录透视用目录占比，扁平切片用当前列表最大值归一化）。
    let barRatio: Double
    let isSelected: Bool
    let isHovered: Bool
    let isStaged: Bool
    let canStage: Bool
    let onHoverChanged: (Bool) -> Void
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

    var body: some View {
        ZStack(alignment: .leading) {
            rowBackground
            HStack(spacing: Theme.spacing8) {
                stageButton
                Button(action: onSelect) {
                    content
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, Theme.spacing12)
            .frame(
                maxWidth: .infinity,
                minHeight: Theme.spaceRowHeight,
                maxHeight: Theme.spaceRowHeight,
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
        .onReliableHover(perform: onHoverChanged)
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
        RoundedRectangle(cornerRadius: Theme.radiusSurface, style: .continuous)
            .fill(
                isSelected
                    ? Theme.railSelectedFill
                    : (isHovered ? Theme.surfaceSubtle : Color.clear)
            )
            .padding(.horizontal, Theme.spacing6)
            .padding(.vertical, Theme.spacing2)
    }

    private var content: some View {
        HStack(spacing: Theme.spacing12) {
            Image(nsImage: SpaceIconCache.icon(for: entry.path))
                .resizable()
                .scaledToFit()
                .frame(width: Theme.spaceRowIconSize, height: Theme.spaceRowIconSize)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: Theme.spacing2) {
                HStack(spacing: Theme.spacing6) {
                    Text(entry.name)
                        .font(Theme.fontBodyMedium)
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    if entry.protected {
                        SpaceTagChip(label: "受保护")
                    }
                }

                Text(subtitle)
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: Theme.spacing12)

            shareBar

            Text(DisplayFormat.byteCount(entry.allocBytes))
                .font(isSelected ? Theme.fontBodyMedium : Theme.fontBody)
                .foregroundStyle(isSelected ? Theme.textPrimary : Theme.textSecondary)
                .monospacedDigit()
                .frame(minWidth: Theme.spaceSizeColumnWidth, alignment: .trailing)

            Image(systemName: "chevron.right")
                .font(Theme.fontMicro)
                .foregroundStyle(Theme.textTertiary(for: contrast))
                .frame(width: Theme.spacing8)
                .opacity(entry.kind == .dir ? 1 : 0)
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
    }

    private var shareBar: some View {
        let clampedRatio = max(0.03, min(1, barRatio))
        return ZStack(alignment: .leading) {
            Capsule()
                .fill(Theme.segmentedTrack)
            Capsule()
                .fill(Theme.accent)
                .frame(width: Theme.spaceShareBarWidth * clampedRatio)
        }
        .frame(width: Theme.spaceShareBarWidth, height: Theme.spaceShareBarHeight)
        .accessibilityHidden(true)
    }

    private var stageButton: some View {
        Button(action: onToggleStage) {
            Image(systemName: isStaged ? "checkmark.circle.fill" : "circle")
                .font(Theme.fontBody)
                .foregroundStyle(
                    isStaged ? Theme.accent : Theme.textTertiary(for: contrast)
                )
                .frame(width: Theme.spacing20, height: Theme.spacing20)
                .opacity(canStage ? 1 : Theme.disabledOpacity)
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
            return "\(parentDirectoryPath) · 仅在云端"
        }
        return "\(parentDirectoryPath) · \(modifiedAge)"
    }

    private var modifiedAge: String {
        guard entry.modifiedUnix > 0 else { return "时间未知" }
        let now = UInt64(Date().timeIntervalSince1970)
        let days = entry.modifiedUnix < now ? (now - entry.modifiedUnix) / 86_400 : 0
        if days > 3_650 {
            return String(DisplayFormat.dateTime(unixSeconds: entry.modifiedUnix).prefix(10))
        }
        return DisplayFormat.age(days: days)
    }

    private var parentDirectoryPath: String {
        let parent = (entry.path as NSString).deletingLastPathComponent
        return DisplayFormat.abbreviatedHomePath(parent)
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
