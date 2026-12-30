import AppKit
import RinseContract
import SwiftUI

/// 第三方软件更新工作台：首次进入自动检查，结果按来源分组；已检查结果会保留直到手动刷新。
struct SoftwareUpdateView: View {
    let softwareUpdates: SoftwareUpdateModel
    let installedApps: [InstalledApp]

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spacing12) {
            if !softwareUpdates.isHomebrewAvailable, softwareUpdates.checkPhase == .done {
                NoticeBox(
                    tone: .caution,
                    icon: "info.circle",
                    title: "未检测到 Homebrew",
                    detail: "已跳过 Homebrew Cask 检查；App Store 与应用内更新分组不受影响。"
                )
            }
            stageContent
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task(id: installedApps.isEmpty) {
            guard !installedApps.isEmpty, softwareUpdates.checkPhase == .idle else { return }
            await softwareUpdates.checkForUpdates(apps: installedApps)
        }
        .alert("退出「\(softwareUpdates.exitRequest?.appName ?? "")」并更新？", isPresented: exitAlert) {
            Button("取消", role: .cancel) { softwareUpdates.cancelExitAndUpgrade() }
            Button("退出应用并更新") { Task { await softwareUpdates.confirmExitAndUpgrade() } }
        } message: {
            Text("应用正在运行。确认后会请求温和退出，再继续升级；不会强制结束进程。")
        }
    }

    private var exitAlert: Binding<Bool> {
        Binding(
            get: { softwareUpdates.exitRequest != nil },
            set: { if !$0 { softwareUpdates.cancelExitAndUpgrade() } }
        )
    }

    @ViewBuilder private var stageContent: some View {
        switch softwareUpdates.checkPhase {
        case .idle:
            stageCard { idleState }
        case .checking:
            stageCard { checkingState }
        case .failed(let message):
            stageCard { failedState(message) }
        case .done:
            SoftwareUpdateGroups(softwareUpdates: softwareUpdates)
        }
    }

    private func stageCard<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .cardChrome()
    }

    private var idleState: some View {
        CenteredMessage(
            title: "检查已安装应用的软件更新",
            detail: "点击检查，查询 Homebrew Cask 与 Sparkle Appcast；App Store 与其余直装应用单独归类。"
        ) {
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(Theme.fontMessageIcon)
                .foregroundStyle(Theme.accent)
                .accessibilityHidden(true)
        } accessory: {
            Button("检查更新") {
                Task { await softwareUpdates.checkForUpdates(apps: installedApps) }
            }
            .buttonStyle(PrimaryButtonStyle())
        }
    }

    private var checkingState: some View {
        CenteredLoadingState(
            title: "正在检查更新…",
            detail: "正在并发查询 Homebrew Cask 与 Sparkle Appcast，并归类已安装应用。",
            controlSize: .regular
        )
        .padding(Theme.spacing24)
    }

    private func failedState(_ message: String) -> some View {
        CenteredMessage(title: "检查更新失败", detail: message) {
            Image(systemName: "exclamationmark.triangle")
                .font(Theme.fontMessageIcon)
                .foregroundStyle(Theme.danger)
                .accessibilityHidden(true)
        } accessory: {
            Button("重试检查") {
                Task { await softwareUpdates.checkForUpdates(apps: installedApps) }
            }
            .buttonStyle(PrimaryButtonStyle())
        }
    }
}

/// 结果卡片。可更新区默认展开，系统托管与需应用内更新区默认折叠。
private struct SoftwareUpdateGroups: View {
    let softwareUpdates: SoftwareUpdateModel
    @State private var showsCandidates = true
    @State private var showsAppStore = false
    @State private var showsInApp = false
    @State private var showsUpToDate = false
    @State private var showsSkipped = false
    /// 跳转定位后短暂高亮的目标条目；与模型中的一次性聚焦请求分离。
    @State private var highlightedID: String?

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.cardGap) {
                    candidatesCard
                    upToDateCard
                    appStoreCard
                    inAppCard
                    if !softwareUpdates.skippedItems.isEmpty {
                        skippedCard
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .scrollIndicators(.never)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .onChange(of: softwareUpdates.focusedItemID) { _, target in
                consumeFocus(target, proxy: proxy)
            }
            .onAppear {
                // 从卸载详情跳入时本视图刚创建，聚焦请求早于 onAppear，需在此补一次。
                consumeFocus(softwareUpdates.focusedItemID, proxy: proxy)
            }
        }
    }

    /// 展开「可更新」、滚动到目标条目并短暂高亮；每个聚焦请求只消费一次。
    @MainActor private func consumeFocus(_ target: String?, proxy: ScrollViewProxy) {
        guard let target else { return }
        showsCandidates = true
        highlightedID = target
        softwareUpdates.clearFocus()
        Task {
            try? await Task.sleep(for: .milliseconds(50))
            withAnimation(nil) { proxy.scrollTo(target, anchor: .center) }
            try? await Task.sleep(for: .seconds(2))
            guard highlightedID == target else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.4)) { highlightedID = nil }
        }
    }

    private var candidatesMeta: String? {
        var parts: [String] = []
        if softwareUpdates.isUpgrading, softwareUpdates.queueTotalCount > 1 {
            let current = min(softwareUpdates.queueCompletedCount + 1, softwareUpdates.queueTotalCount)
            parts.append("正在更新 \(current) / \(softwareUpdates.queueTotalCount)")
        }
        if let lastCheckedAt = softwareUpdates.lastCheckedAt {
            parts.append("上次检查 \(lastCheckedAt.formatted(.dateTime.hour().minute()))")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var candidatesCard: some View {
        let items = softwareUpdates.visibleItems
        return UpdateDisclosureGroup(
            isExpanded: $showsCandidates,
            title: "可更新",
            count: items.count,
            subtitle: candidatesMeta
        ) {
            if softwareUpdates.isUpgrading {
                Button("取消排队") { softwareUpdates.cancelPendingUpdates() }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(!softwareUpdates.items.contains { $0.actionState == .queued })
            } else if softwareUpdates.upgradeableCount > 0 {
                Button("全部更新（\(softwareUpdates.upgradeableCount)）") {
                    Task { await softwareUpdates.upgradeAllHomebrew() }
                }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(softwareUpdates.isChecking)
            }
        } content: {
            if items.isEmpty {
                Text(
                    softwareUpdates.isHomebrewAvailable
                        ? "当前已检测应用均为最新版本"
                        : "未发现可更新项；未检测到 Homebrew，Sparkle 应用已检查。"
                )
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textTertiary(for: contrast))
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                let lastID = items.last?.id
                VStack(spacing: 0) {
                    ForEach(items) { item in
                        SoftwareUpdateCandidateRow(
                            item: item,
                            stageLabel: item.actionState == .updating ? softwareUpdates.activeUpgradeStageLabel : nil,
                            onUpgrade: { Task { await softwareUpdates.upgrade(itemID: item.id) } },
                            onSkip: { softwareUpdates.skipVersion(for: item.id) }
                        )
                        .id(item.id)
                        .background {
                            if highlightedID == item.id {
                                RoundedRectangle(cornerRadius: Theme.radiusRow, style: .continuous)
                                    .fill(Theme.accent.opacity(Theme.tintFillOpacity))
                            }
                        }
                        if item.id != lastID {
                            Hairline(color: Theme.borderSubtle)
                        }
                    }
                }
            }
        }
    }

    private var skippedCard: some View {
        UpdateDisclosureGroup(
            isExpanded: $showsSkipped,
            title: "已跳过",
            count: softwareUpdates.skippedItems.count
        ) {
            VStack(spacing: Theme.spacing8) {
                ForEach(softwareUpdates.skippedItems) { item in
                    HStack(spacing: Theme.spacing12) {
                        FileIconView(path: item.app.path, size: Theme.spacing24)
                        VStack(alignment: .leading, spacing: Theme.spacing2) {
                            Text(item.app.name)
                                .font(Theme.fontBody)
                                .foregroundStyle(Theme.textPrimary)
                                .lineLimit(1)
                            Text("\(item.currentVersion) → 跳过 \(item.targetVersion)")
                                .font(Theme.fontCaptionMono)
                                .foregroundStyle(Theme.textSecondary)
                                .monospacedDigit()
                                .lineLimit(1)
                        }
                        Spacer(minLength: Theme.spacing8)
                        Button("恢复提醒") { softwareUpdates.unskip(bundleID: item.app.bundleID) }
                            .buttonStyle(SecondaryButtonStyle())
                    }
                }
            }
        }
    }

    private var upToDateCard: some View {
        UpdateDisclosureGroup(
            isExpanded: $showsUpToDate,
            title: "已是最新",
            count: softwareUpdates.upToDateApps.count
        ) {
            if softwareUpdates.upToDateApps.isEmpty {
                Text("未检测到已是最新的 Homebrew 或 Sparkle 应用。")
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(spacing: Theme.spacing8) {
                    ForEach(softwareUpdates.upToDateApps) { app in
                        SoftwareUpdateCompactRow(app: app)
                    }
                }
            }
        }
    }

    private var appStoreCard: some View {
        UpdateDisclosureGroup(
            isExpanded: $showsAppStore,
            title: "App Store 管理",
            count: softwareUpdates.appStoreApps.count,
            subtitle: "由系统检查并安装更新"
        ) {
            Button("打开 App Store 更新页") { openAppStoreUpdates() }
                .buttonStyle(SecondaryButtonStyle())
                .help("在 App Store 查看更新")
        } content: {
            VStack(alignment: .leading, spacing: Theme.spacing8) {
                ForEach(softwareUpdates.appStoreApps) { app in
                    SoftwareUpdateCompactRow(app: app)
                }
            }
        }
    }

    private var inAppCard: some View {
        UpdateDisclosureGroup(
            isExpanded: $showsInApp,
            title: "需应用内更新",
            count: softwareUpdates.inAppManagedApps.count,
            subtitle: "未识别标准更新源，请在应用内检查"
        ) {
            VStack(alignment: .leading, spacing: Theme.spacing8) {
                ForEach(softwareUpdates.inAppManagedApps) { app in
                    SoftwareUpdateCompactRow(app: app)
                }
            }
        }
    }

    private func openAppStoreUpdates() {
        guard let url = URL(string: "macappstore://showUpdatesPage") else { return }
        NSWorkspace.shared.open(url)
    }
}

/// 可折叠陶瓷浮卡分组：标题行始终显示数量与可选右侧动作，详情仅在展开时出现。
private struct UpdateDisclosureGroup<HeaderAccessory: View, Content: View>: View {
    @Binding var isExpanded: Bool
    let title: String
    let count: Int
    let subtitle: String?
    @ViewBuilder let headerAccessory: () -> HeaderAccessory
    @ViewBuilder let content: () -> Content

    @Environment(\.colorSchemeContrast) private var contrast

    init(
        isExpanded: Binding<Bool>,
        title: String,
        count: Int,
        subtitle: String? = nil,
        @ViewBuilder headerAccessory: @escaping () -> HeaderAccessory,
        @ViewBuilder content: @escaping () -> Content
    ) {
        _isExpanded = isExpanded
        self.title = title
        self.count = count
        self.subtitle = subtitle
        self.headerAccessory = headerAccessory
        self.content = content
    }

    init(
        isExpanded: Binding<Bool>,
        title: String,
        count: Int,
        subtitle: String? = nil,
        @ViewBuilder content: @escaping () -> Content
    ) where HeaderAccessory == EmptyView {
        self.init(
            isExpanded: isExpanded,
            title: title,
            count: count,
            subtitle: subtitle,
            headerAccessory: { EmptyView() },
            content: content
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Theme.spacing8) {
                Button {
                    isExpanded.toggle()
                } label: {
                    HStack(spacing: Theme.spacing8) {
                        Image(systemName: "chevron.right")
                            .font(Theme.fontInlineIcon)
                            .foregroundStyle(Theme.textSecondary)
                            .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        Text(title)
                            .font(Theme.fontCardTitle)
                            .foregroundStyle(Theme.textPrimary)
                        Text("\(count)")
                            .font(Theme.fontCaption)
                            .foregroundStyle(Theme.textTertiary(for: contrast))
                            .monospacedDigit()
                        if let subtitle {
                            Text("· \(subtitle)")
                                .font(Theme.fontCaption)
                                .foregroundStyle(Theme.textTertiary(for: contrast))
                                .monospacedDigit()
                                .lineLimit(1)
                        }
                        Spacer()
                    }
                    .frame(minHeight: Theme.spacing28)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(isExpanded ? "已展开" : "已折叠")
                headerAccessory()
            }
            if isExpanded {
                content()
                    .padding(.top, Theme.spacing8)
            }
        }
        .padding(.horizontal, Theme.spacing16)
        .padding(.vertical, Theme.spacing12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardChrome()
    }
}
