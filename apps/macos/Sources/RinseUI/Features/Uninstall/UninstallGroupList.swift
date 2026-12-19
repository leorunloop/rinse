import AppKit
import RinseContract
import SwiftUI

/// 右卡内部连续关联清单：浅纸分组条 + 发丝线表格行，不再套小卡片。
struct UninstallGroupList: View {
    let model: UninstallModel
    let plan: UninstallPlanReport

    @Environment(\.colorSchemeContrast) private var contrast
    @State private var collapsed: Set<UninstallCategory> = []
    @State private var hoveredItemID: String?

    private var groups: [(category: UninstallCategory, items: [UninstallItem])] {
        var order: [UninstallCategory] = []
        var grouped: [UninstallCategory: [UninstallItem]] = [:]
        for item in plan.items {
            if grouped[item.category] == nil { order.append(item.category) }
            grouped[item.category, default: []].append(item)
        }
        return order.map { ($0, grouped[$0] ?? []) }
    }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(groups, id: \.category) { group in
                groupSection(group)
            }
        }
        .onReliableHover { inside in
            if !inside { hoveredItemID = nil }
        }
    }

    private func groupSection(_ group: (category: UninstallCategory, items: [UninstallItem])) -> some View {
        let allChecked =
            !group.items.isEmpty
            && group.items.allSatisfy { model.checkedItemIDs.contains($0.id) }
        let expanded = !collapsed.contains(group.category)
        let bytes = group.items.reduce(0) { $0 + $1.bytes }
        return VStack(spacing: 0) {
            HStack(spacing: Theme.spacing8) {
                checkButton(checked: allChecked, label: "全选\(group.category.uninstallLabel)") {
                    model.setCategory(group.category, checked: !allChecked)
                }
                .disabled(group.items.isEmpty)
                categoryIcon(group.category)
                Button {
                    if expanded {
                        collapsed.insert(group.category)
                    } else {
                        collapsed.remove(group.category)
                    }
                } label: {
                    HStack(spacing: Theme.spacing8) {
                        Text(group.category.uninstallLabel)
                            .font(Theme.fontCaption)
                            .foregroundStyle(Theme.textSecondary)
                        Text("\(group.items.count) 项")
                            .font(Theme.fontMicro)
                            .foregroundStyle(Theme.textTertiary(for: contrast))
                        Spacer()
                        Text(UninstallFormat.byteCount(bytes))
                            .font(Theme.fontCaptionMono)
                            .foregroundStyle(Theme.textSecondary)
                            .monospacedDigit()
                        Image(systemName: expanded ? "chevron.down" : "chevron.right")
                            .font(Theme.fontMicro)
                            .foregroundStyle(Theme.textTertiary(for: contrast))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, Theme.spacing16)
            .padding(.vertical, Theme.spacing6)
            .background(Theme.surfaceSubtle)

            if expanded {
                VStack(spacing: Theme.spacing2) {
                    ForEach(group.items) { item in
                        UninstallItemRow(
                            item: item,
                            checked: model.checkedItemIDs.contains(item.id),
                            isHovered: hoveredItemID == item.id,
                            onHoverChanged: { hovering in
                                if hovering {
                                    hoveredItemID = item.id
                                } else if hoveredItemID == item.id {
                                    hoveredItemID = nil
                                }
                            },
                            onToggle: { model.toggleItem(item.id) }
                        )
                    }
                }
                .padding(.vertical, Theme.spacing4)
            }
        }
    }

    @ViewBuilder private func categoryIcon(_ category: UninstallCategory) -> some View {
        if category == .appBundle {
            Image(nsImage: NSWorkspace.shared.icon(forFile: plan.app.path))
                .resizable()
                .scaledToFit()
                .frame(width: Theme.spacing24, height: Theme.spacing24)
                .accessibilityHidden(true)
        } else {
            Image(systemName: category.uninstallSystemImage)
                .font(Theme.fontTitle)
                .foregroundStyle(Theme.accent)
                .frame(width: Theme.spacing24, height: Theme.spacing24)
                .background(
                    Theme.accentSubtle,
                    in: RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous)
                )
                .accessibilityHidden(true)
        }
    }

    private func checkButton(
        checked: Bool,
        label: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                .font(Theme.fontCardIcon)
                .foregroundStyle(checked ? Theme.accent : Theme.textTertiary(for: contrast))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// 单条关联项：无行间分割线，悬停浮出内缩圆角浅纸底，右侧保留固定访达槽位避免数字抖动。
private struct UninstallItemRow: View {
    let item: UninstallItem
    let checked: Bool
    let isHovered: Bool
    let onHoverChanged: (Bool) -> Void
    let onToggle: () -> Void

    @Environment(\.colorSchemeContrast) private var contrast

    private static let finderSlotWidth: CGFloat = 20

    var body: some View {
        HStack(alignment: .center, spacing: Theme.spacing8) {
            Button(action: onToggle) {
                Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                    .font(Theme.fontCardIcon)
                    .foregroundStyle(checked ? Theme.accent : Theme.textTertiary(for: contrast))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(checked ? "取消勾选 \(name)" : "勾选 \(name)")

            itemIcon

            VStack(alignment: .leading, spacing: Theme.spacing2) {
                HStack(spacing: Theme.spacing6) {
                    Text(name)
                        .font(Theme.fontBodyMedium)
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    if item.confidence == .heuristic {
                        Text("弱关联")
                            .font(Theme.fontMicro)
                            .foregroundStyle(Theme.caution)
                            .padding(.horizontal, Theme.spacing4)
                            .padding(.vertical, Theme.spacing2)
                            .background(Theme.caution.opacity(Theme.tintFillOpacity), in: Capsule())
                            .help(item.matchReason)
                    }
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
            Group {
                if isHovered {
                    Button {
                        NSWorkspace.shared.selectFile(item.path, inFileViewerRootedAtPath: "")
                    } label: {
                        Image(systemName: "folder")
                            .font(Theme.fontInlineIcon)
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .buttonStyle(.plain)
                    .help("在访达中显示")
                    .accessibilityLabel("在访达中显示 \(name)")
                }
            }
            .frame(width: Self.finderSlotWidth, alignment: .trailing)
        }
        .padding(.horizontal, Theme.spacing8)
        .padding(.vertical, Theme.spacing8)
        .background(
            RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous)
                .fill(isHovered ? Theme.surfaceSubtle : Color.clear)
        )
        .padding(.horizontal, Theme.spacing8)
        .contentShape(Rectangle())
        .onReliableHover(perform: onHoverChanged)
    }

    private var name: String {
        (item.path as NSString).lastPathComponent
    }

    private var itemIcon: some View {
        Image(nsImage: UninstallFileIconCache.icon(for: item.path))
            .resizable()
            .scaledToFit()
            .frame(width: Theme.spacing24, height: Theme.spacing24)
            .accessibilityHidden(true)
    }
}
