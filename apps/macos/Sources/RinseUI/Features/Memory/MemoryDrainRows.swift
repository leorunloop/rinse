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

    private enum Tab: Hashable, CaseIterable {
        case subprocesses
        case apps
        case protected

        var title: String {
            switch self {
            case .subprocesses: "后台进程"
            case .apps: "应用占用"
            case .protected: "系统进程"
            }
        }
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
        SegmentedPillControl(
            options: Tab.allCases,
            selection: selectedTab,
            title: \.title,
            count: { tab in "\(tabCount(for: tab))" }
        ) { tab in
            confirmingPID = nil
            confirmingGroupID = nil
            selectedTab = tab
        }
    }

    private func tabCount(for tab: Tab) -> Int {
        switch tab {
        case .subprocesses: model.resettableSubprocesses.count
        case .apps: model.appGroups.count
        case .protected: model.protectedGroups.count
        }
    }

    private func listCard(availableHeight: CGFloat) -> some View {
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
        .cardChrome()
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
        SearchField(
            placeholder: "筛选应用",
            text: $appSearchText,
            style: .capsule,
            clearLabel: "清空应用筛选"
        )
        .frame(width: Metrics.searchWidth)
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
                icon: FileIconCache.optionalIcon(for: group.bundlePath),
                size: Metrics.iconSize
            )

            VStack(alignment: .leading, spacing: Theme.spacing2) {
                HStack(spacing: Theme.spacing6) {
                    Text(group.name)
                        .font(Theme.fontBodyMedium)
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    if group.growth?.isLeakingSuspected == true {
                        StatusBadge(
                            title: "持续上涨",
                            foreground: Theme.caution,
                            background: Theme.caution.opacity(Theme.tintFillOpacity),
                            horizontalPadding: Theme.spacing4
                        )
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
                icon: FileIconCache.optionalIcon(for: group.bundlePath),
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
