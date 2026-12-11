import AppKit
import RinseContract
import SwiftUI

/// 内存释放的分层列表：推荐、使用中、膨胀子进程与系统只读。
struct MemoryDrainRows: View {
    @Bindable var model: MemoryDrainModel

    @Environment(\.colorSchemeContrast) private var contrast
    @State private var isShowingProtected = false
    private static let iconSize: CGFloat = 24

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.spacing16) {
                if let notice = model.resetNotice {
                    resetNotice(notice)
                }
                recommendedSection
                optionalSection
                if !model.resettableSubprocesses.isEmpty {
                    MemoryDrainSubprocessSection(model: model)
                }
                protectedSection
            }
            .padding(.horizontal, Theme.spacing20)
            .padding(.vertical, Theme.spacing16)
        }
        .scrollIndicators(.automatic)
    }

    private func resetNotice(_ notice: String) -> some View {
        HStack(alignment: .center, spacing: Theme.spacing8) {
            Image(systemName: "info.circle")
                .foregroundStyle(Theme.textSecondary)
                .accessibilityHidden(true)
            Text(notice)
                .font(Theme.fontMicro)
                .foregroundStyle(Theme.textSecondary)
            Spacer(minLength: Theme.spacing8)
            Button {
                model.dismissResetNotice()
            } label: {
                Image(systemName: "xmark")
                    .font(Theme.fontCaption)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭重置提示")
        }
        .padding(.horizontal, Theme.spacing12)
        .padding(.vertical, Theme.spacing8)
        .background(
            Theme.surfaceSubtle,
            in: RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous)
        )
    }

    private var recommendedSection: some View {
        VStack(alignment: .leading, spacing: Theme.spacing8) {
            HStack(spacing: Theme.spacing8) {
                Text("推荐释放 · 无窗口后台应用")
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textPrimary)
                Text("\(model.recommendedGroups.count)")
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                Spacer()
                if !model.recommendedGroups.isEmpty {
                    Button(
                        model.selectedGroupIDs.isSuperset(of: model.recommendedGroups.map(\.id))
                            ? "取消" : "全选"
                    ) {
                        if model.selectedGroupIDs.isSuperset(of: model.recommendedGroups.map(\.id)) {
                            model.deselectAllRecommended()
                        } else {
                            model.selectAllRecommended()
                        }
                    }
                    .buttonStyle(TextButtonStyle())
                }
            }
            if model.recommendedGroups.isEmpty {
                Text("没有可安全释放的无窗口后台应用。")
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                    .padding(.vertical, Theme.spacing8)
            } else {
                ForEach(model.recommendedGroups) { group in
                    MemoryDrainGroupRow(
                        group: group,
                        checked: model.isSelected(group),
                        reason: nil,
                        onToggle: { model.toggleSelection(group) }
                    )
                }
            }
        }
    }

    private var optionalSection: some View {
        VStack(alignment: .leading, spacing: Theme.spacing8) {
            Text("使用中的后台应用")
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textPrimary)
            if model.optionalGroups.isEmpty {
                Text("没有其他可手动选择的应用。")
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
            } else {
                ForEach(model.optionalGroups) { group in
                    MemoryDrainGroupRow(
                        group: group,
                        checked: model.isSelected(group),
                        reason: model.optionalReason(for: group),
                        onToggle: { model.toggleSelection(group) }
                    )
                }
            }
        }
    }

    private var protectedSection: some View {
        VStack(alignment: .leading, spacing: Theme.spacing8) {
            Button {
                isShowingProtected.toggle()
            } label: {
                HStack(spacing: Theme.spacing4) {
                    Text("系统关键进程 · \(model.protectedGroups.count)")
                    Image(systemName: isShowingProtected ? "chevron.down" : "chevron.right")
                }
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textTertiary(for: contrast))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isShowingProtected {
                ForEach(model.protectedGroups) { group in
                    HStack(alignment: .center, spacing: Theme.spacing8) {
                        MemoryDrainIcon(icon: MemoryDrainIconCache.icon(for: group.bundlePath), size: Self.iconSize)
                            .foregroundStyle(Theme.textTertiary(for: contrast))
                        VStack(alignment: .leading, spacing: Theme.spacing2) {
                            Text(group.name)
                                .font(Theme.fontBodyMedium)
                                .foregroundStyle(Theme.textSecondary)
                            Text(group.protectedReason ?? "系统进程，不可退出")
                                .font(Theme.fontMicro)
                                .foregroundStyle(Theme.textTertiary(for: contrast))
                                .lineLimit(2)
                        }
                        Spacer(minLength: Theme.spacing8)
                        Text(DisplayFormat.byteCount(group.footprintBytes))
                            .font(Theme.fontCaptionMono)
                            .foregroundStyle(Theme.textTertiary(for: contrast))
                            .monospacedDigit()
                    }
                    .padding(.vertical, Theme.spacing4)
                }
            }
        }
    }
}

/// 一条可勾选的应用分组。
private struct MemoryDrainGroupRow: View {
    let group: MemoryProcessGroup
    let checked: Bool
    let reason: String?
    let onToggle: () -> Void

    @Environment(\.colorSchemeContrast) private var contrast
    private static let iconSize: CGFloat = 28

    var body: some View {
        HStack(alignment: .center, spacing: Theme.spacing8) {
            Button(action: onToggle) {
                Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                    .font(Theme.fontCardIcon)
                    .foregroundStyle(checked ? Theme.accent : Theme.textTertiary(for: contrast))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(checked ? "取消勾选 \(group.name)" : "勾选 \(group.name)")

            MemoryDrainIcon(icon: MemoryDrainIconCache.icon(for: group.bundlePath), size: Self.iconSize)
                .foregroundStyle(Theme.textTertiary(for: contrast))

            VStack(alignment: .leading, spacing: Theme.spacing2) {
                HStack(spacing: Theme.spacing6) {
                    Text(group.name)
                        .font(Theme.fontBodyMedium)
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    if let reason {
                        Text(reason)
                            .font(Theme.fontMicro)
                            .foregroundStyle(Theme.textSecondary)
                            .padding(.horizontal, Theme.spacing4)
                            .padding(.vertical, Theme.spacing2)
                            .background(Theme.surfaceSubtle, in: Capsule())
                    }
                    if group.growth?.isLeakingSuspected == true {
                        Text("持续上涨")
                            .font(Theme.fontMicro)
                            .foregroundStyle(Theme.caution)
                            .padding(.horizontal, Theme.spacing4)
                            .padding(.vertical, Theme.spacing2)
                            .background(Theme.caution.opacity(Theme.tintFillOpacity), in: Capsule())
                    }
                }
                Text("\(group.processCount) 个进程")
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
            }
            Spacer(minLength: Theme.spacing8)
            Text(DisplayFormat.byteCount(group.footprintBytes))
                .font(Theme.fontCaptionMono)
                .foregroundStyle(Theme.textSecondary)
                .monospacedDigit()
        }
        .padding(.horizontal, Theme.spacing12)
        .padding(.vertical, Theme.spacing8)
        .background(Theme.surfaceSubtle, in: RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous))
    }
}

/// 应用图标：按路径缓存，空路径直接回退到 SF Symbol。
@MainActor
private enum MemoryDrainIconCache {
    private static var cache: [String: NSImage] = [:]

    static func icon(for path: String?) -> NSImage? {
        guard let path, !path.isEmpty else { return nil }
        if let cached = cache[path] { return cached }
        let image = NSWorkspace.shared.icon(forFile: path)
        cache[path] = image
        return image
    }
}

/// 有真实图标时显示图标，否则显示中性的齿轮占位。
private struct MemoryDrainIcon: View {
    let icon: NSImage?
    let size: CGFloat

    var body: some View {
        if let icon {
            Image(nsImage: icon)
                .resizable()
                .scaledToFit()
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        } else {
            Image(systemName: "gearshape")
                .font(Theme.fontTitle)
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        }
    }
}
