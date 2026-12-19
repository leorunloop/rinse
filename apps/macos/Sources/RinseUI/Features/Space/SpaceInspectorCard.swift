import AppKit
import RinseContract
import SwiftUI

/// 空间结果页右侧即时检查器：紧凑身份头、体积主卡、主要占用、详细信息与单行操作栏。
struct SpaceInspectorCard: View {
    let entry: SpaceEntry?
    let sameNameCount: Int
    let isDirectoryMode: Bool
    let isStaged: Bool
    let canStage: Bool
    let isApplying: Bool
    let onLoadTopChildren: (SpaceEntry) async -> [SpaceEntry]
    let onOpenDirectory: (SpaceEntry) -> Void
    let onPreview: (SpaceEntry) -> Void
    let onReveal: (SpaceEntry) -> Void
    let onTrash: (SpaceEntry) -> Void
    let onGuide: (SpaceGuideTarget) -> Void

    @Environment(\.colorSchemeContrast) private var contrast
    @State private var thumbnail: NSImage?
    @State private var topChildren: [SpaceEntry] = []
    @State private var creationDateText: String?

    var body: some View {
        Group {
            if let entry { populatedCard(entry) } else { emptyCard }
        }
        .frame(
            minWidth: Theme.spaceInspectorWidth,
            maxWidth: Theme.spaceInspectorWidth,
            maxHeight: .infinity,
            alignment: .top
        )
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous)
                .strokeBorder(Theme.cardBorder(for: contrast, isHovered: false))
        }
        .shadow(color: Theme.cardShadow, radius: Theme.cardShadowRadius, x: 0, y: Theme.cardShadowY)
        .task(id: entry?.path) {
            thumbnail = nil
            topChildren = []
            creationDateText = nil
            guard let entry else { return }
            creationDateText = Self.readCreationDate(at: entry.path)
            if entry.kind == .dir {
                topChildren = await onLoadTopChildren(entry)
            } else {
                thumbnail = await SpaceThumbnailCache.thumbnail(for: entry.path)
            }
        }
    }

    private func populatedCard(_ entry: SpaceEntry) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: Theme.spacing16) {
                    identityHeader(entry)
                    heroMetricCard(entry)

                    if entry.kind == .dir, !topChildren.isEmpty {
                        topChildrenSection(entry)
                    } else if let thumbnail {
                        thumbnailPreview(thumbnail, entry: entry)
                    }

                    detailsSection(entry)

                    if let notice = calloutNotice(entry) {
                        calloutBanner(notice, entry: entry)
                    }
                }
                .padding(.bottom, Theme.spacing12)
            }
            .scrollIndicators(.never)

            VStack(spacing: Theme.spacing12) {
                Hairline(color: Theme.borderSubtle)
                actionsSection(entry)
            }
        }
        .padding(Theme.spacing20)
    }

    private func identityHeader(_ entry: SpaceEntry) -> some View {
        HStack(alignment: .center, spacing: Theme.spacing12) {
            Image(nsImage: SpaceIconCache.icon(for: entry.path))
                .resizable()
                .scaledToFit()
                .frame(width: Theme.spaceInspectorHeaderIconSize, height: Theme.spaceInspectorHeaderIconSize)
                .shadow(
                    color: Theme.cardShadow,
                    radius: Theme.secondaryShadowHoverRadius,
                    x: 0,
                    y: Theme.secondaryShadowHoverY
                )
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: Theme.spacing4) {
                Text(entry.name)
                    .font(Theme.fontCardTitle)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Text(identitySubtitle(entry))
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                    .monospacedDigit()
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
    }

    private func heroMetricCard(_ entry: SpaceEntry) -> some View {
        VStack(alignment: .leading, spacing: Theme.spacing8) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.spacing8) {
                Text(DisplayFormat.byteCount(entry.allocBytes))
                    .font(Theme.fontInspectorHero)
                    .foregroundStyle(Theme.textPrimary)
                    .monospacedDigit()
                Spacer(minLength: Theme.spacing4)
                if isDirectoryMode {
                    Text("占当前目录 \(sharePercent(entry))")
                        .font(Theme.fontMicro)
                        .foregroundStyle(Theme.accent)
                        .monospacedDigit()
                        .padding(.horizontal, Theme.spacing8)
                        .padding(.vertical, Theme.spacing4)
                        .background(Theme.accentSubtle, in: Capsule())
                        .fixedSize()
                }
            }

            if isDirectoryMode {
                GeometryReader { proxy in
                    let clamped = max(0.03, min(1, entry.shareRatio))
                    ZStack(alignment: .leading) {
                        Capsule().fill(Theme.segmentedTrack)
                        Capsule().fill(Theme.accent).frame(width: proxy.size.width * clamped)
                    }
                }
                .frame(height: Theme.spaceShareBarHeight)
                .accessibilityHidden(true)
            }

            Text(sizeBreakdownCaption(entry))
                .font(Theme.fontMicro)
                .foregroundStyle(Theme.textTertiary(for: contrast))
                .monospacedDigit()
                .lineLimit(1)
        }
        .padding(Theme.spacing12)
        .background(
            Theme.surfaceSubtle,
            in: RoundedRectangle(cornerRadius: Theme.radiusSurface, style: .continuous)
        )
    }

    private func topChildrenSection(_ entry: SpaceEntry) -> some View {
        let ceiling = max(1, topChildren.map(\.allocBytes).max() ?? 1)
        return VStack(alignment: .leading, spacing: Theme.spacing8) {
            HStack {
                Text("主要占用")
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                Spacer(minLength: Theme.spacing8)
                Button {
                    onOpenDirectory(entry)
                } label: {
                    HStack(spacing: Theme.spacing2) {
                        Text("进入目录")
                        Image(systemName: "chevron.right")
                    }
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.accent)
                }
                .buttonStyle(.plain)
            }

            VStack(spacing: Theme.spacing8) {
                ForEach(topChildren) { child in
                    topChildRow(child, ceiling: ceiling)
                }
            }
        }
    }

    private func topChildRow(_ child: SpaceEntry, ceiling: UInt64) -> some View {
        let ratio = max(0.06, min(1, Double(child.allocBytes) / Double(ceiling)))
        return HStack(spacing: Theme.spacing8) {
            Image(nsImage: SpaceIconCache.icon(for: child.path))
                .resizable()
                .scaledToFit()
                .frame(width: Theme.spaceInspectorChildIconSize, height: Theme.spaceInspectorChildIconSize)
                .accessibilityHidden(true)

            Text(child.name)
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)

            Spacer(minLength: Theme.spacing4)

            ZStack(alignment: .leading) {
                Capsule().fill(Theme.segmentedTrack)
                Capsule().fill(Theme.accent).frame(width: Theme.spaceInspectorMiniBarWidth * ratio)
            }
            .frame(width: Theme.spaceInspectorMiniBarWidth, height: Theme.spaceShareBarHeight)
            .accessibilityHidden(true)

            Text(DisplayFormat.byteCount(child.allocBytes))
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textSecondary)
                .monospacedDigit()
                .frame(minWidth: Theme.spacing32 + Theme.spacing28, alignment: .trailing)
        }
    }

    private func thumbnailPreview(_ image: NSImage, entry: SpaceEntry) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.radiusSurface, style: .continuous)
        return Image(nsImage: image)
            .resizable()
            .scaledToFill()
            .frame(maxWidth: .infinity)
            .frame(height: Theme.spaceInspectorPreviewHeight)
            .background(Theme.surfaceSubtle)
            .clipShape(shape)
            .contentShape(shape)
            .onTapGesture { onPreview(entry) }
            .help("点击快速查看")
    }

    private func detailsSection(_ entry: SpaceEntry) -> some View {
        VStack(alignment: .leading, spacing: Theme.spacing8) {
            Text("详细信息")
                .font(Theme.fontMicro)
                .foregroundStyle(Theme.textTertiary(for: contrast))

            metaRow("最后修改", value: modifiedValue(entry))
            if let creationDateText {
                metaRow("创建时间", value: creationDateText)
            }

            HStack(alignment: .center, spacing: Theme.spacing8) {
                Text("所在位置")
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                Spacer(minLength: Theme.spacing8)
                Button {
                    onReveal(entry)
                } label: {
                    HStack(spacing: Theme.spacing4) {
                        Image(systemName: "folder.fill")
                            .font(Theme.fontMicro)
                            .foregroundStyle(Theme.accent)
                        Text(parentPath(entry.path))
                            .font(Theme.fontCaption)
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                .buttonStyle(.plain)
                .help("在 Finder 中显示位置")
            }
        }
    }

    private func metaRow(_ label: String, value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.spacing8) {
            Text(label)
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textTertiary(for: contrast))
            Spacer(minLength: Theme.spacing8)
            Text(value)
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textPrimary)
                .monospacedDigit()
                .lineLimit(1)
        }
    }

    private enum CalloutNotice {
        case duplicates(Int)
        case protected(String)
        case cloudOnly
    }

    private func calloutNotice(_ entry: SpaceEntry) -> CalloutNotice? {
        if entry.protected {
            return .protected(entry.protectedReason ?? "受系统保护，不可直接移入废纸篓")
        }
        if entry.tags.contains(.dataless) { return .cloudOnly }
        if sameNameCount > 1 { return .duplicates(sameNameCount - 1) }
        return nil
    }

    private func calloutBanner(_ notice: CalloutNotice, entry: SpaceEntry) -> some View {
        let icon: String
        let text: String
        let tint: Color
        switch notice {
        case .duplicates(let others):
            icon = "exclamationmark.triangle"
            text = "当前列表另有 \(others) 份同名文件"
            tint = Theme.caution
        case .protected(let reason):
            icon = "lock"
            text = reason
            tint = Theme.textSecondary
        case .cloudOnly:
            icon = "icloud"
            text = "仅存云端，不占本地物理空间"
            tint = Theme.textSecondary
        }

        return HStack(spacing: Theme.spacing6) {
            Image(systemName: icon).font(Theme.fontMicro).foregroundStyle(tint)
            Text(text)
                .font(Theme.fontMicro)
                .foregroundStyle(tint == Theme.caution ? Theme.textPrimary : Theme.textSecondary)
                .lineLimit(2)
            Spacer(minLength: 0)
            if let guide = entry.guide, guide != .unknown {
                Button(guide == .clean ? "前往清理" : "前往卸载") { onGuide(guide) }
                    .buttonStyle(.plain)
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.accent)
            }
        }
        .padding(.horizontal, Theme.spacing12)
        .padding(.vertical, Theme.spacing8)
        .background(
            tint == Theme.caution ? Theme.caution.opacity(Theme.tintFillOpacity) : Theme.surfaceSubtle,
            in: RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous)
        )
    }

    private func actionsSection(_ entry: SpaceEntry) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.radiusSurface, style: .continuous)
        return HStack(spacing: Theme.spacing8) {
            if entry.kind != .dir {
                Button {
                    onPreview(entry)
                } label: {
                    Image(systemName: "eye")
                        .font(Theme.fontCaption)
                        .foregroundStyle(Theme.textPrimary)
                        .frame(width: Theme.spaceInspectorButtonHeight, height: Theme.spaceInspectorButtonHeight)
                        .background(Theme.segmentedTrack, in: shape)
                        .contentShape(shape)
                }
                .buttonStyle(.plain)
                .help("快速查看 (空格)")
                .accessibilityLabel("快速查看")
            }

            Button {
                onReveal(entry)
            } label: {
                Label("Finder", systemImage: "arrow.up.forward.square")
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textPrimary)
                    .frame(
                        minWidth: entry.kind == .dir
                            ? Theme.spaceInspectorFinderMinWidth
                            : Theme.spaceInspectorFileFinderMinWidth,
                        minHeight: Theme.spaceInspectorButtonHeight
                    )
                    .padding(.horizontal, Theme.spacing8)
                    .background(Theme.segmentedTrack, in: shape)
                    .contentShape(shape)
            }
            .buttonStyle(.plain)
            .help("在 Finder 中显示")

            Button {
                onTrash(entry)
            } label: {
                Label(isStaged ? "审阅移入" : "移入废纸篓", systemImage: "trash")
                    .font(Theme.fontAction)
                    .foregroundStyle(Theme.onAccent)
                    .frame(maxWidth: .infinity, minHeight: Theme.spaceInspectorButtonHeight)
                    .background(Theme.accent, in: shape)
                    .contentShape(shape)
            }
            .buttonStyle(.plain)
            .opacity(!canStage || isApplying ? Theme.disabledOpacity : 1)
            .disabled(!canStage || isApplying)
        }
    }

    private var emptyCard: some View {
        VStack(spacing: Theme.spacing8) {
            Image(systemName: "doc.text.magnifyingglass")
                .font(Theme.fontMessageIcon)
                .foregroundStyle(Theme.textTertiary(for: contrast))
            Text("选中任意项目查看详情")
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textSecondary)
            Text("支持方向键切换与空格快速查看")
                .font(Theme.fontMicro)
                .foregroundStyle(Theme.textTertiary(for: contrast))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(Theme.spacing24)
    }

    private func identitySubtitle(_ entry: SpaceEntry) -> String {
        if entry.kind == .dir {
            return "目录 · 共 \(DisplayFormat.groupedCount(UInt64(entry.itemCount))) 项"
        }
        let ext = (entry.name as NSString).pathExtension.uppercased()
        switch ext.lowercased() {
        case "app": return "macOS 应用程序"
        case "zip", "tar", "gz", "tgz", "dmg", "pkg": return "归档或安装包"
        case "mp4", "mov", "mkv": return "视频文件"
        case "json", "db", "sqlite": return "数据文件"
        case "": return "文件"
        default: return "\(ext) 文件"
        }
    }

    private func sharePercent(_ entry: SpaceEntry) -> String {
        DisplayFormat.percent(max(0, min(1, entry.shareRatio)) * 100)
    }

    private func sizeBreakdownCaption(_ entry: SpaceEntry) -> String {
        let alloc = DisplayFormat.byteCount(entry.allocBytes)
        guard entry.logicalBytes > 0 else { return "物理占用 \(alloc)" }
        return "物理占用 \(alloc) · 逻辑大小 \(DisplayFormat.byteCount(entry.logicalBytes))"
    }

    private func modifiedValue(_ entry: SpaceEntry) -> String {
        guard entry.modifiedUnix > 0 else { return DisplayFormat.unavailable }
        let now = UInt64(Date().timeIntervalSince1970)
        let days = entry.modifiedUnix < now ? (now - entry.modifiedUnix) / 86_400 : 0
        let dayPart = String(DisplayFormat.dateTime(unixSeconds: entry.modifiedUnix).prefix(10))
        return days > 3_650 ? dayPart : "\(DisplayFormat.age(days: days)) · \(dayPart)"
    }

    private func parentPath(_ path: String) -> String {
        DisplayFormat.abbreviatedHomePath((path as NSString).deletingLastPathComponent)
    }

    private static func readCreationDate(at path: String) -> String? {
        guard let values = try? URL(fileURLWithPath: path).resourceValues(forKeys: [.creationDateKey]),
            let date = values.creationDate
        else { return nil }
        let unix = UInt64(max(0, date.timeIntervalSince1970))
        guard unix > 0 else { return nil }
        return String(DisplayFormat.dateTime(unixSeconds: unix).prefix(10))
    }
}
