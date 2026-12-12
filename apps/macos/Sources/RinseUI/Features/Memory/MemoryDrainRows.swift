import AppKit
import RinseContract
import SwiftUI

/// 内存释放内容区：分段查看后台进程、应用占用与系统进程。
struct MemoryDrainRows: View {
    @Bindable var model: MemoryDrainModel
    @Binding var confirmingPID: Int32?
    @Binding var confirmingGroupID: String?

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selectedTab: Tab = .subprocesses
    @State private var appSearchText = ""
    @State private var tabContentHeights: [Tab: CGFloat] = [:]
    @State private var headerHeight: CGFloat = 0
    @Namespace private var tabNamespace

    private enum Tab: Hashable {
        case subprocesses
        case apps
        case protected
    }

    private enum Metrics {
        static let iconSize: CGFloat = 24
        static let dividerLeadingInset: CGFloat = 52
        static let searchWidth: CGFloat = 190
    }

    var body: some View {
        GeometryReader { geometry in
            listCard(availableHeight: geometry.size.height)
        }
        .onChange(of: selectedTab) {
            appSearchText = ""
            confirmingPID = nil
            confirmingGroupID = nil
        }
    }

    private var toolbar: some View {
        HStack(spacing: Theme.spacing12) {
            tabBar
            Spacer(minLength: 0)
            if selectedTab == .apps {
                appSearchField
            }
        }
    }

    private var tabBar: some View {
        HStack(spacing: 0) {
            tabButton(
                .subprocesses,
                title: "后台进程",
                count: model.resettableSubprocesses.count
            )
            tabButton(.apps, title: "应用占用", count: model.appGroups.count)
            tabButton(.protected, title: "系统进程", count: model.protectedGroups.count)
        }
        .padding(Theme.segmentedPadding)
        .background(Theme.segmentedTrack, in: Capsule())
    }

    private func tabButton(_ tab: Tab, title: String, count: Int) -> some View {
        let isSelected = selectedTab == tab
        return Button {
            confirmingPID = nil
            confirmingGroupID = nil
            withAnimation(reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration)) {
                selectedTab = tab
            }
        } label: {
            HStack(spacing: Theme.spacing4) {
                Text(title)
                    .foregroundStyle(isSelected ? Theme.textPrimary : Theme.textSecondary)
                Text("\(count)")
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                    .monospacedDigit()
            }
            .font(Theme.fontCaption)
            .padding(.horizontal, Theme.spacing12)
            .padding(.vertical, Theme.spacing6)
            .background {
                if isSelected {
                    Capsule()
                        .fill(Theme.surface)
                        .matchedGeometryEffect(id: "memoryDrainTab", in: tabNamespace)
                        .shadow(
                            color: Theme.cardShadow.opacity(Theme.segmentedShadowOpacity),
                            radius: Theme.segmentedShadowRadius,
                            x: 0,
                            y: Theme.segmentedShadowY
                        )
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    private func listCard(availableHeight: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous)
        let available = max(availableHeight, 0)
        let contentHeight = tabContentHeights[selectedTab] ?? 0
        let maxScrollHeight = max(available - headerHeight, 0)
        let scrollHeight =
            contentHeight > 0
            ? min(contentHeight, maxScrollHeight)
            : maxScrollHeight
        let cardHeight = min(headerHeight + scrollHeight, available)

        return VStack(spacing: 0) {
            cardHeader

            ScrollView(.vertical) {
                VStack(spacing: 0) {
                    tabContent
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGFloat.self) { proxy in
                    proxy.size.height
                } action: { height in
                    tabContentHeights[selectedTab] = height
                }
            }
            .frame(height: scrollHeight)
            .id(selectedTab)
            .scrollIndicators(.automatic)
            .scrollBounceBehavior(.basedOnSize)
        }
        .frame(height: cardHeight)
        .animation(reduceMotion ? nil : Theme.gentleSpring, value: cardHeight)
        .background(Theme.surface, in: shape)
        .clipShape(shape)
        .clipped()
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
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var cardHeader: some View {
        VStack(spacing: 0) {
            toolbar
                .padding(.horizontal, Theme.spacing16)
                .padding(.vertical, Theme.spacing12)

            Divider()
                .overlay(Theme.borderSubtle)
        }
        .background(Theme.surface)
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.height
        } action: { height in
            headerHeight = height
        }
    }

    @ViewBuilder private var tabContent: some View {
        switch selectedTab {
        case .subprocesses:
            MemoryDrainSubprocessSection(
                model: model,
                confirmingPID: $confirmingPID,
                confirmingGroupID: $confirmingGroupID
            )
        case .apps:
            appContent
        case .protected:
            protectedContent
        }
    }

    @ViewBuilder private var appContent: some View {
        if model.appGroups.isEmpty {
            emptyState("没有可展示的应用内存占用。")
        } else if filteredAppGroups.isEmpty {
            emptyState("没有匹配“\(trimmedAppSearch)”的应用")
        } else {
            ForEach(Array(filteredAppGroups.enumerated()), id: \.element.id) { item in
                if item.offset > 0 { rowDivider }
                appRow(item.element)
            }
        }
    }

    private var appSearchField: some View {
        HStack(spacing: Theme.spacing6) {
            Image(systemName: "magnifyingglass")
                .font(Theme.fontMicro)
                .foregroundStyle(Theme.textTertiary(for: contrast))
                .accessibilityHidden(true)

            TextField("筛选应用", text: $appSearchText)
                .textFieldStyle(.plain)
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textPrimary)

            if !appSearchText.isEmpty {
                Button {
                    appSearchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(Theme.fontMicro)
                        .foregroundStyle(Theme.textTertiary(for: contrast))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清空应用筛选")
            }
        }
        .padding(.horizontal, Theme.spacing8)
        .frame(width: Metrics.searchWidth, height: Theme.spacing28)
        .background(Theme.segmentedTrack, in: Capsule())
    }

    private var trimmedAppSearch: String {
        appSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var filteredAppGroups: [MemoryProcessGroup] {
        let query = trimmedAppSearch
        guard !query.isEmpty else { return model.appGroups }
        return model.appGroups.filter {
            $0.name.localizedCaseInsensitiveContains(query)
        }
    }

    @ViewBuilder private var protectedContent: some View {
        if model.protectedGroups.isEmpty {
            emptyState("没有可展示的系统关键进程。")
        } else {
            ForEach(Array(model.protectedGroups.enumerated()), id: \.element.id) { item in
                if item.offset > 0 { rowDivider }
                protectedRow(item.element)
            }
        }
    }

    private func appRow(_ group: MemoryProcessGroup) -> some View {
        HStack(alignment: .center, spacing: Theme.spacing12) {
            MemoryDrainIcon(
                icon: MemoryDrainIconCache.icon(for: group.bundlePath),
                size: Metrics.iconSize
            )

            VStack(alignment: .leading, spacing: Theme.spacing2) {
                HStack(spacing: Theme.spacing6) {
                    Text(group.name)
                        .font(Theme.fontBodyMedium)
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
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
            Spacer(minLength: Theme.spacing12)
            Text(DisplayFormat.byteCount(group.footprintBytes))
                .font(Theme.fontCaptionMono)
                .foregroundStyle(Theme.textSecondary)
                .monospacedDigit()
        }
        .padding(.horizontal, Theme.spacing16)
        .padding(.vertical, Theme.spacing12)
    }

    private func protectedRow(_ group: MemoryProcessGroup) -> some View {
        HStack(alignment: .center, spacing: Theme.spacing12) {
            MemoryDrainIcon(
                icon: MemoryDrainIconCache.icon(for: group.bundlePath),
                size: Metrics.iconSize
            )
            VStack(alignment: .leading, spacing: Theme.spacing2) {
                Text(group.name)
                    .font(Theme.fontBodyMedium)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                Text(group.protectedReason ?? "系统关键进程，只读")
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                    .lineLimit(2)
            }
            Spacer(minLength: Theme.spacing12)
            Text(DisplayFormat.byteCount(group.footprintBytes))
                .font(Theme.fontCaptionMono)
                .foregroundStyle(Theme.textTertiary(for: contrast))
                .monospacedDigit()
        }
        .padding(.horizontal, Theme.spacing16)
        .padding(.vertical, Theme.spacing12)
    }

    private var rowDivider: some View {
        Divider()
            .overlay(Theme.borderSubtle)
            .padding(.leading, Metrics.dividerLeadingInset)
            .padding(.trailing, Theme.spacing16)
    }

    private func emptyState(_ text: String) -> some View {
        Text(text)
            .font(Theme.fontCaption)
            .foregroundStyle(Theme.textTertiary(for: contrast))
            .frame(maxWidth: .infinity)
            .padding(.vertical, Theme.spacing32)
    }
}

/// 应用图标：按路径缓存，空路径直接回退到 SF Symbol。
@MainActor
enum MemoryDrainIconCache {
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
struct MemoryDrainIcon: View {
    let icon: NSImage?
    let size: CGFloat

    @Environment(\.colorSchemeContrast) private var contrast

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
                .foregroundStyle(Theme.textTertiary(for: contrast))
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        }
    }
}
