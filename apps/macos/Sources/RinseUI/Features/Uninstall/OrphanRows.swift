import AppKit
import RinseContract
import SwiftUI

/// 分组行：内缩圆角选中态、轻量已选徽标；无 Bundle ID 时用类别名补足副文。
struct OrphanGroupRow: View {
    let group: OrphanGroup
    let selected: Bool
    let onSelect: () -> Void

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: Theme.spacing4) {
                HStack {
                    Text(group.inferredName)
                        .font(Theme.fontBodyMedium)
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    Spacer(minLength: Theme.spacing4)
                    Text(UninstallFormat.byteCount(group.totalBytes))
                        .font(Theme.fontCaptionMono)
                        .foregroundStyle(Theme.textSecondary)
                        .monospacedDigit()
                }
                if let bundleID = group.inferredBundleID, !bundleID.isEmpty {
                    Text(bundleID)
                        .font(Theme.fontMicro)
                        .foregroundStyle(Theme.textTertiary(for: contrast))
                        .lineLimit(1)
                }
                Text(subtitle)
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                    .lineLimit(1)
            }
            .padding(.horizontal, Theme.spacing12)
            .padding(.vertical, Theme.spacing8)
            .background(rowBackground)
            .contentShape(RoundedRectangle(cornerRadius: Theme.spacing8, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(
            reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration),
            value: isHovered
        )
        .accessibilityLabel("\(group.inferredName)，\(group.items.count) 项")
    }

    private var subtitle: String {
        var parts: [String] = []
        if group.inferredBundleID?.isEmpty ?? true,
            let category = group.items.first?.category
        {
            parts.append(category.uninstallLabel)
        }
        parts.append("\(group.items.count) 项")
        if let ageText {
            parts.append(ageText)
        }
        return parts.joined(separator: " · ")
    }

    private var rowBackground: some View {
        RoundedRectangle(cornerRadius: Theme.spacing8, style: .continuous)
            .fill(selected ? Theme.railSelectedFill : (isHovered ? Theme.surfaceSubtle : Color.clear))
    }

    private var ageText: String? {
        guard let ageDays = group.ageDays else { return nil }
        return ageDays == 0 ? "今天变动" : "\(ageDays) 天未变动"
    }
}

/// 孤立残留条目：单色 SF Symbol、自然路径、固定访达槽位。
struct OrphanResidueRow: View {
    let item: UninstallItem
    let checked: Bool
    let onToggle: () -> Void

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    private static let finderSlotWidth: CGFloat = 20

    var body: some View {
        HStack(alignment: .center, spacing: Theme.spacing8) {
            Button(action: onToggle) {
                Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                    .font(Theme.fontCardIcon)
                    .foregroundStyle(checked ? Theme.accent : Theme.textTertiary(for: contrast))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(checked ? "取消勾选" : "勾选")

            Image(systemName: iconName)
                .font(Theme.fontTitle)
                .foregroundStyle(Theme.textTertiary(for: contrast))
                .frame(width: Theme.spacing24, height: Theme.spacing24)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: Theme.spacing2) {
                HStack(spacing: Theme.spacing6) {
                    Text((item.path as NSString).lastPathComponent)
                        .font(Theme.fontBodyMedium)
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    Text(item.category.uninstallLabel)
                        .font(Theme.fontMicro)
                        .foregroundStyle(Theme.textSecondary)
                        .padding(.horizontal, Theme.spacing4)
                        .padding(.vertical, Theme.spacing2)
                        .background(Theme.surfaceSubtle, in: Capsule())
                    if item.requiresAdmin {
                        Image(systemName: "lock.fill")
                            .font(Theme.fontInlineIcon)
                            .foregroundStyle(Theme.caution)
                            .help("需要管理员权限")
                    }
                }
                Text(UninstallPathFormat.homePath(item.path))
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: Theme.spacing8)
            Text(UninstallFormat.byteCount(item.bytes))
                .font(Theme.fontCaptionMono)
                .foregroundStyle(Theme.textSecondary)
                .monospacedDigit()
            Button {
                NSWorkspace.shared.selectFile(item.path, inFileViewerRootedAtPath: "")
            } label: {
                Image(systemName: "folder")
                    .font(Theme.fontInlineIcon)
                    .foregroundStyle(Theme.textSecondary)
            }
            .buttonStyle(.plain)
            .help("在访达中显示")
            .accessibilityLabel("在访达中显示")
            .opacity(isHovered ? 1 : 0)
            .allowsHitTesting(isHovered)
            .frame(width: Self.finderSlotWidth, alignment: .trailing)
        }
        .padding(.horizontal, Theme.spacing16)
        .padding(.vertical, Theme.spacing8)
        .background(isHovered ? Theme.surfaceSubtle : Theme.surface)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .animation(
            reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration),
            value: isHovered
        )
    }

    private var iconName: String {
        switch item.category {
        case .preferences, .preferencesByHost, .launchAgent, .systemLaunchAgent,
            .systemLaunchDaemon, .pkgReceipts:
            return "doc.text"
        default:
            return "folder"
        }
    }
}
