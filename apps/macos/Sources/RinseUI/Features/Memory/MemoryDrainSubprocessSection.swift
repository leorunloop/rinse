import RinseContract
import SwiftUI

/// 膨胀子进程与独立后台服务：按宿主应用归组、原地展开并逐条确认重置。
struct MemoryDrainSubprocessSection: View {
    @Bindable var model: MemoryDrainModel
    @Binding var confirmingPID: Int32?
    @Binding var confirmingGroupID: String?

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var expandedGroupIDs: Set<String> = []
    @State private var hoveredGroupID: String?

    private enum Metrics {
        static let iconSize: CGFloat = 24
        static let dividerLeadingInset: CGFloat = 52
        static let actionSlotWidth: CGFloat = 76
    }

    var body: some View {
        Group {
            if model.subprocessGroups.isEmpty {
                emptyState
            } else {
                ForEach(
                    Array(model.subprocessGroups.enumerated()),
                    id: \.element.id
                ) { item in
                    if item.offset > 0 { rowDivider }
                    groupRow(item.element)
                    expandedChildren(of: item.element)
                }
            }
        }
        .onReliableHover { inside in
            if !inside { hoveredGroupID = nil }
        }
    }

    private var emptyState: some View {
        Text("暂无 ≥ 256 MB 的膨胀后台进程")
            .font(Theme.fontCaption)
            .foregroundStyle(Theme.textTertiary(for: contrast))
            .frame(maxWidth: .infinity)
            .padding(.vertical, Theme.spacing32)
    }

    @ViewBuilder private func groupRow(_ group: SubprocessGroup) -> some View {
        if group.targets.count == 1, let target = group.targets.first {
            singleRow(group: group, target: target)
        } else {
            multiRow(group)
        }
    }

    private func singleRow(group: SubprocessGroup, target: SubprocessResetTarget) -> some View {
        HStack(alignment: .center, spacing: Theme.spacing12) {
            MemoryDrainIcon(
                icon: FileIconCache.optionalIcon(for: group.bundlePath),
                size: Metrics.iconSize
            )

            VStack(alignment: .leading, spacing: Theme.spacing2) {
                Text(group.displayName)
                    .font(Theme.fontBodyMedium)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                Text(singleSubtitle(group: group, target: target))
                    .font(Theme.fontMicro)
                    .foregroundStyle(
                        isConfirming(target) ? Theme.caution : Theme.textTertiary(for: contrast)
                    )
                    .lineLimit(1)
            }
            Spacer(minLength: Theme.spacing12)
            Text(DisplayFormat.byteCount(target.footprintBytes))
                .font(Theme.fontCaptionMono)
                .foregroundStyle(Theme.textSecondary)
                .monospacedDigit()
            actionSlot {
                if isConfirming(target) {
                    confirmButtons(target)
                } else {
                    resetButton(target)
                }
            }
        }
        .padding(.horizontal, Theme.spacing16)
        .padding(.vertical, Theme.spacing12)
    }

    private func multiRow(_ group: SubprocessGroup) -> some View {
        let isExpanded = expandedGroupIDs.contains(group.id)
        let isHovered = hoveredGroupID == group.id

        return Button {
            toggleGroup(group)
        } label: {
            HStack(alignment: .center, spacing: Theme.spacing12) {
                MemoryDrainIcon(
                    icon: FileIconCache.optionalIcon(for: group.bundlePath),
                    size: Metrics.iconSize
                )

                VStack(alignment: .leading, spacing: Theme.spacing2) {
                    Text(group.displayName)
                        .font(Theme.fontBodyMedium)
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    Text("\(group.targets.count) 个后台进程")
                        .font(Theme.fontMicro)
                        .foregroundStyle(Theme.textTertiary(for: contrast))
                        .lineLimit(1)
                }
                Spacer(minLength: Theme.spacing12)
                Text(DisplayFormat.byteCount(group.totalFootprintBytes))
                    .font(Theme.fontCaptionMono)
                    .foregroundStyle(Theme.textSecondary)
                    .monospacedDigit()
                actionSlot {
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(Theme.fontCaption)
                        .foregroundStyle(
                            isHovered
                                ? Theme.textPrimary
                                : Theme.textTertiary(for: contrast)
                        )
                        .background {
                            Circle()
                                .fill(isHovered ? Theme.rowHoverFill : Color.clear)
                                .frame(width: Theme.spacing24, height: Theme.spacing24)
                        }
                }
            }
            .padding(.horizontal, Theme.spacing16)
            .padding(.vertical, Theme.spacing12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel(group: group, isExpanded: isExpanded))
        .onReliableHover { hovering in
            if hovering {
                hoveredGroupID = group.id
            } else if hoveredGroupID == group.id {
                hoveredGroupID = nil
            }
        }
    }

    @ViewBuilder private func expandedChildren(of group: SubprocessGroup) -> some View {
        if expandedGroupIDs.contains(group.id) {
            groupActionBar(group)
            ForEach(group.targets) { target in
                childDivider
                childRow(target)
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .opacity.combined(with: .move(edge: .top))
                    )
            }
        }
    }

    private func groupActionBar(_ group: SubprocessGroup) -> some View {
        HStack(spacing: Theme.spacing8) {
            Text("重置仅结束子进程，不关闭宿主应用")
                .font(Theme.fontMicro)
                .foregroundStyle(Theme.textTertiary(for: contrast))
                .lineLimit(1)
                .layoutPriority(1)

            Spacer(minLength: Theme.spacing8)

            if confirmingGroupID == group.id {
                SubprocessConfirmResetButton(
                    label: "确认重置全部",
                    isDisabled: model.isBusy
                ) {
                    confirmingGroupID = nil
                    Task { await model.resetSubprocessGroup(group) }
                }
                SubprocessCancelResetButton(isDisabled: model.isBusy) {
                    confirmingGroupID = nil
                }
                .accessibilityLabel("取消重置全部")
            } else {
                SubprocessGroupResetButton(
                    title: model.resettingGroupID == group.id ? "重置中" : "全部重置",
                    isDisabled: model.isBusy
                ) {
                    confirmingPID = nil
                    confirmingGroupID = group.id
                }
            }
        }
        .padding(.leading, Metrics.dividerLeadingInset)
        .padding(.trailing, Theme.spacing16)
        .padding(.vertical, Theme.spacing8)
        .background(Theme.surfaceSubtle)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Theme.borderSubtle)
                .frame(height: Theme.hairlineWidth)
        }
    }

    private func childRow(_ target: SubprocessResetTarget) -> some View {
        HStack(alignment: .center, spacing: Theme.spacing12) {
            VStack(alignment: .leading, spacing: Theme.spacing2) {
                Text(target.name)
                    .font(Theme.fontBody)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                if isConfirming(target) {
                    Text("仅结束此进程，不关闭宿主应用")
                        .font(Theme.fontMicro)
                        .foregroundStyle(Theme.caution)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: Theme.spacing12)
            Text(DisplayFormat.byteCount(target.footprintBytes))
                .font(Theme.fontCaptionMono)
                .foregroundStyle(Theme.textSecondary)
                .monospacedDigit()
            actionSlot {
                if isConfirming(target) {
                    confirmButtons(target)
                } else {
                    resetButton(target)
                }
            }
        }
        .padding(.leading, Metrics.dividerLeadingInset)
        .padding(.trailing, Theme.spacing16)
        .padding(.vertical, Theme.spacing8)
        .background(Theme.surfaceSubtle)
    }

    private func resetButton(_ target: SubprocessResetTarget) -> some View {
        SubprocessResetButton(
            title: model.resettingPID == target.pid ? "重置中" : "重置",
            isDisabled: model.isBusy
        ) {
            confirmingGroupID = nil
            confirmingPID = target.pid
        }
        .accessibilityLabel("重置 \(target.name)")
    }

    private func confirmButtons(_ target: SubprocessResetTarget) -> some View {
        HStack(spacing: Theme.spacing4) {
            SubprocessConfirmResetButton(
                label: "确认",
                isDisabled: model.isBusy
            ) {
                confirmingPID = nil
                Task { await model.resetSubprocess(target) }
            }
            SubprocessCancelResetButton(
                isDisabled: model.isBusy
            ) {
                confirmingPID = nil
            }
            .accessibilityLabel("取消重置 \(target.name)")
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private func actionSlot<Content: View>(
        @ViewBuilder content: () -> Content
    ) -> some View {
        content()
            .frame(width: Metrics.actionSlotWidth, alignment: .trailing)
    }

    private func toggleGroup(_ group: SubprocessGroup) {
        withAnimation(reduceMotion ? nil : Theme.gentleSpring) {
            if expandedGroupIDs.contains(group.id) {
                expandedGroupIDs.remove(group.id)
                if confirmingGroupID == group.id {
                    confirmingGroupID = nil
                }
                if let pid = confirmingPID,
                    group.targets.contains(where: { $0.pid == pid })
                {
                    confirmingPID = nil
                }
            } else {
                expandedGroupIDs.insert(group.id)
            }
        }
    }

    private func singleSubtitle(
        group: SubprocessGroup,
        target: SubprocessResetTarget
    ) -> String {
        let subtitle = target.name == group.displayName ? "后台服务" : target.name
        guard isConfirming(target) else { return subtitle }
        return "\(subtitle) · 仅结束此进程，不关闭宿主应用"
    }

    private func isConfirming(_ target: SubprocessResetTarget) -> Bool {
        confirmingPID == target.pid
    }

    private func accessibilityLabel(group: SubprocessGroup, isExpanded: Bool) -> String {
        let action = isExpanded ? "收起" : "展开"
        return "\(action) \(group.displayName) 的 \(group.targets.count) 个后台进程"
    }

    private var rowDivider: some View {
        Divider()
            .overlay(Theme.borderSubtle)
            .padding(.leading, Metrics.dividerLeadingInset)
            .padding(.trailing, Theme.spacing16)
    }

    private var childDivider: some View {
        Divider()
            .overlay(Theme.borderSubtle)
            .padding(.leading, Metrics.dividerLeadingInset)
            .padding(.trailing, Theme.spacing16)
    }

}
