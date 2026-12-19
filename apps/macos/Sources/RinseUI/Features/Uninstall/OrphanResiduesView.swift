import AppKit
import RinseContract
import SwiftUI

/// 孤立残留审阅页：双陶瓷浮卡工作台，左分组、右条目与内嵌操作栏。
struct OrphanResiduesView: View {
    let orphans: OrphanModel
    let onRequestCleanup: () -> Void

    @Environment(\.colorSchemeContrast) private var contrast
    @State private var hoveredGroupID: String?
    @State private var hoveredItemID: String?
    private static let railWidth: CGFloat = 276

    var body: some View {
        Group {
            switch orphans.scanPhase {
            case .idle, .scanning:
                stageCard { scanningState }
            case .failed(let message):
                stageCard { failedState(message) }
            case .done(let report):
                if report.groups.isEmpty {
                    stageCard { emptyState }
                } else {
                    reviewContent
                }
            }
        }
        .task {
            if orphans.scanPhase == .idle {
                await orphans.scan()
            }
        }
    }

    private func stageCard<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous)
        return content()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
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

    private var scanningState: some View {
        VStack(spacing: Theme.spacing12) {
            ProgressView()
                .controlSize(.regular)
            Text("正在反向扫描孤立残留…")
                .font(Theme.fontTitle)
                .foregroundStyle(Theme.textPrimary)
            Text("正在比对已安装应用与系统组件白名单，只读不改动任何文件。")
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
        }
        .padding(Theme.spacing24)
        .accessibilityElement(children: .combine)
    }

    private func failedState(_ message: String) -> some View {
        CenteredMessage(title: "孤立残留扫描失败", detail: message) {
            Image(systemName: "exclamationmark.triangle")
                .font(Theme.fontMessageIcon)
                .foregroundStyle(Theme.danger)
                .accessibilityHidden(true)
        } accessory: {
            Button("重试扫描") { Task { await orphans.scan() } }
                .buttonStyle(PrimaryButtonStyle())
        }
    }

    private var emptyState: some View {
        CenteredMessage(
            title: "未发现孤立残留",
            detail: "本机残留目录中未检测到可确认的孤立文件。"
        ) {
            Image(systemName: "checkmark.circle")
                .font(Theme.fontMessageIcon)
                .foregroundStyle(Theme.safe)
                .accessibilityHidden(true)
        } accessory: {
            Button("重新扫描") { Task { await orphans.scan() } }
                .buttonStyle(SecondaryButtonStyle())
        }
    }

    private var reviewContent: some View {
        HStack(alignment: .top, spacing: Theme.cardGap) {
            groupSidebar
            groupDetail
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var groupSidebar: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous)
        return VStack(spacing: 0) {
            toolbar
            Hairline(color: Theme.borderSubtle)
            groupList
            railFooter
        }
        .frame(width: Self.railWidth)
        .frame(maxHeight: .infinity, alignment: .top)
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

    private var toolbar: some View {
        HStack(spacing: Theme.spacing8) {
            HStack(spacing: Theme.spacing6) {
                Image(systemName: "magnifyingglass")
                    .font(Theme.fontInlineIcon)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                TextField(
                    "搜索残留分组",
                    text: Binding(
                        get: { orphans.searchText },
                        set: { orphans.searchText = $0 }
                    )
                )
                .textFieldStyle(.plain)
                .font(Theme.fontBody)
                .foregroundStyle(Theme.textPrimary)
            }
            .padding(.horizontal, Theme.spacing8)
            .padding(.vertical, Theme.spacing6)
            .background(
                Theme.surfaceSubtle,
                in: RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous)
                    .strokeBorder(Theme.borderSubtle, lineWidth: Theme.hairlineWidth)
            }

            Menu {
                ForEach(OrphanSortOrder.allCases) { order in
                    Button {
                        orphans.sortOrder = order
                    } label: {
                        if orphans.sortOrder == order {
                            Label(order.label, systemImage: "checkmark")
                        } else {
                            Text(order.label)
                        }
                    }
                }
            } label: {
                HStack(spacing: Theme.spacing4) {
                    Image(systemName: "arrow.up.arrow.down")
                    Text(orphans.sortOrder.label)
                }
                .font(Theme.fontMicro)
                .foregroundStyle(Theme.textSecondary)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
        .padding(.horizontal, Theme.spacing12)
        .padding(.vertical, Theme.spacing12)
    }

    @ViewBuilder private var groupList: some View {
        if orphans.visibleGroups.isEmpty {
            Text(orphans.searchText.isEmpty ? "没有可审阅的孤立分组" : "没有匹配的分组")
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textTertiary(for: contrast))
                .padding(Theme.spacing16)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            ScrollView {
                LazyVStack(spacing: Theme.spacing2) {
                    ForEach(orphans.visibleGroups) { group in
                        OrphanGroupRow(
                            group: group,
                            selected: orphans.selectedGroupID == group.id,
                            isHovered: hoveredGroupID == group.id,
                            onHoverChanged: { hovering in
                                if hovering {
                                    hoveredGroupID = group.id
                                } else if hoveredGroupID == group.id {
                                    hoveredGroupID = nil
                                }
                            }
                        ) {
                            orphans.select(group)
                        }
                    }
                }
                .padding(Theme.spacing8)
            }
            .scrollIndicators(.never)
            .onReliableHover { inside in
                if !inside { hoveredGroupID = nil }
            }
            .onChange(of: orphans.visibleGroups.count) { hoveredGroupID = nil }
        }
    }

    private var railFooter: some View {
        VStack(spacing: 0) {
            Hairline(color: Theme.borderSubtle)
            HStack(spacing: Theme.spacing8) {
                Text("孤立残留")
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                Spacer()
                Text("共 \(orphans.groups.count) 组")
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                    .monospacedDigit()
            }
            .padding(.horizontal, Theme.spacing20)
            .padding(.vertical, Theme.spacing12)
        }
    }

    @ViewBuilder private var groupDetail: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous)
        VStack(spacing: 0) {
            if let group = orphans.selectedGroup {
                groupHero(group)
                Hairline(color: Theme.borderSubtle)
                tableHeader(group)
                itemsList(group)
                Hairline(color: Theme.borderSubtle)
                actionBar
            } else {
                CenteredMessage(
                    title: "选择一组孤立残留",
                    detail: "逐组核对路径后，再勾选需要移入废纸篓的条目。"
                ) {
                    Image(systemName: "sidebar.left")
                        .font(Theme.fontMessageIcon)
                        .foregroundStyle(Theme.accent)
                        .accessibilityHidden(true)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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

    private func groupHero(_ group: OrphanGroup) -> some View {
        return VStack(spacing: 0) {
            HStack(alignment: .top, spacing: Theme.spacing16) {
                Image(systemName: "archivebox")
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.accent)
                    .frame(width: Theme.spacing24, height: Theme.spacing24)
                    .background(Theme.accentSubtle, in: RoundedRectangle(cornerRadius: Theme.radiusChip))
                VStack(alignment: .leading, spacing: Theme.spacing4) {
                    Text(group.inferredName)
                        .font(Theme.fontTitle)
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    if let bundleID = group.inferredBundleID, !bundleID.isEmpty {
                        Text(bundleID)
                            .font(Theme.fontCaptionMono)
                            .foregroundStyle(Theme.textTertiary(for: contrast))
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: Theme.spacing8)
                VStack(alignment: .trailing, spacing: Theme.spacing2) {
                    Text(UninstallFormat.byteCount(group.totalBytes))
                        .font(Theme.fontTitle)
                        .foregroundStyle(Theme.textPrimary)
                        .monospacedDigit()
                }
            }
            .padding(.horizontal, Theme.spacing20)
            .padding(.vertical, Theme.spacing12)

            if hasPermissionNote(for: group) {
                HStack(spacing: Theme.spacing4) {
                    Image(systemName: "info.circle")
                    Text("含 0 B 条目，可能仅因无权限读取")
                        .lineLimit(1)
                }
                .font(Theme.fontMicro)
                .foregroundStyle(Theme.textTertiary(for: contrast))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Theme.spacing20)
                .padding(.bottom, Theme.spacing12)
            }
        }
    }

    private func hasPermissionNote(for group: OrphanGroup) -> Bool {
        guard orphans.report?.notes.contains(where: { $0.contains("完全磁盘访问") }) == true else {
            return false
        }
        return group.items.contains { $0.bytes == 0 }
    }

    private func tableHeader(_ group: OrphanGroup) -> some View {
        HStack(spacing: Theme.spacing8) {
            Text("关联文件 · \(group.items.count) 项")
                .font(Theme.fontMicro)
                .foregroundStyle(Theme.textTertiary(for: contrast))
            Spacer()
            Text("大小")
                .font(Theme.fontMicro)
                .foregroundStyle(Theme.textTertiary(for: contrast))
        }
        .padding(.horizontal, Theme.spacing16)
        .padding(.vertical, Theme.spacing6)
        .background(Theme.surfaceSubtle)
    }

    private func itemsList(_ group: OrphanGroup) -> some View {
        ScrollView {
            LazyVStack(spacing: Theme.spacing2) {
                ForEach(group.items) { item in
                    OrphanResidueRow(
                        item: item,
                        checked: orphans.checkedItemIDs.contains(item.id),
                        isHovered: hoveredItemID == item.id,
                        onHoverChanged: { hovering in
                            if hovering {
                                hoveredItemID = item.id
                            } else if hoveredItemID == item.id {
                                hoveredItemID = nil
                            }
                        }
                    ) {
                        orphans.toggleItem(item.id)
                    }
                }
            }
            .padding(.vertical, Theme.spacing6)
        }
        .id(group.id)
        .scrollIndicators(.never)
        .onReliableHover { inside in
            if !inside { hoveredItemID = nil }
        }
        .onChange(of: group.id) { hoveredItemID = nil }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var selectionSummary: String {
        "已选 \(orphans.checkedItems.count) 项 · 约 \(UninstallFormat.byteCount(orphans.checkedBytes))"
    }

    private var actionBar: some View {
        HStack(spacing: Theme.spacing12) {
            Text(selectionSummary)
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textSecondary)
                .monospacedDigit()
            Spacer()
            Button("移入废纸篓") {
                onRequestCleanup()
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(orphans.checkedItems.isEmpty)
        }
        .padding(.horizontal, Theme.spacing20)
        .padding(.vertical, Theme.spacing12)
        .background(Theme.surfaceSubtle)
    }
}
