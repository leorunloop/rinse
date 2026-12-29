import AppKit
import RinseContract
import SwiftUI

/// 分组行：内缩圆角选中态、轻量已选徽标；无 Bundle ID 时用类别名补足副文。
struct OrphanGroupRow: View {
    let group: OrphanGroup
    let selected: Bool
    let isHovered: Bool
    let onHoverChanged: (Bool) -> Void
    let onSelect: () -> Void

    @Environment(\.colorSchemeContrast) private var contrast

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
            .listRowBackground(isSelected: selected, isHovered: isHovered, cornerRadius: Theme.radiusRow)
            .contentShape(RoundedRectangle(cornerRadius: Theme.radiusRow, style: .continuous))
        }
        .buttonStyle(.plain)
        .onReliableHover(perform: onHoverChanged)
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

    private var ageText: String? {
        guard let ageDays = group.ageDays else { return nil }
        return ageDays == 0 ? "今天变动" : "\(ageDays) 天未变动"
    }
}

/// 孤立残留条目：单色 SF Symbol、自然路径、固定访达槽位。
struct OrphanResidueRow: View {
    let item: UninstallItem
    let checked: Bool
    let isHovered: Bool
    let onHoverChanged: (Bool) -> Void
    let onToggle: () -> Void

    @Environment(\.colorSchemeContrast) private var contrast

    private static let finderSlotWidth: CGFloat = 20

    var body: some View {
        HStack(alignment: .center, spacing: Theme.spacing8) {
            SelectionCircleButton(
                isSelected: checked,
                tracksHover: false,
                accessibilityLabel: checked ? "取消勾选" : "勾选",
                action: onToggle
            )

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
                    StatusBadge(
                        title: item.category.uninstallLabel,
                        foreground: Theme.textSecondary,
                        background: Theme.surfaceSubtle,
                        horizontalPadding: Theme.spacing4
                    )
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
                FinderActions.reveal(path: item.path)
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
        .padding(.horizontal, Theme.spacing8)
        .padding(.vertical, Theme.spacing8)
        .listRowBackground(isHovered: isHovered)
        .padding(.horizontal, Theme.spacing8)
        .contentShape(Rectangle())
        .onReliableHover(perform: onHoverChanged)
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
