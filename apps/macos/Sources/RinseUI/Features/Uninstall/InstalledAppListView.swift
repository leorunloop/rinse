import AppKit
import RinseContract
import SwiftUI

/// 应用列表左栏：一张独立陶瓷浮卡，搜索/排序同行，列表与页脚用发丝线分隔。
struct InstalledAppListView: View {
    let model: UninstallModel

    @Environment(\.colorSchemeContrast) private var contrast
    @State private var hoveredAppID: String?
    private static let railWidth: CGFloat = 276

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Hairline(color: Theme.borderSubtle)
            appList
            railFooter
        }
        .frame(width: Self.railWidth)
        .frame(maxHeight: .infinity, alignment: .top)
        .cardChrome()
    }

    private var toolbar: some View {
        HStack(spacing: Theme.spacing8) {
            SearchField(
                placeholder: "搜索应用",
                text: Binding(
                    get: { model.searchText },
                    set: { model.searchText = $0 }
                )
            )

            SortOrderMenu(
                selection: Binding(
                    get: { model.sortOrder },
                    set: { model.sortOrder = $0 }
                ),
                label: \.label
            )
        }
        .padding(.horizontal, Theme.spacing12)
        .padding(.vertical, Theme.spacing12)
    }

    @ViewBuilder private var appList: some View {
        if model.appsPhase == .loading && model.installedApps.isEmpty {
            statusMessage("正在读取已安装应用…", color: Theme.textSecondary) {
                ProgressView().controlSize(.small)
            }
        } else if case .failed(let message) = model.appsPhase {
            VStack(alignment: .leading, spacing: Theme.spacing4) {
                Text("读取应用列表失败")
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.danger)
                Text(message)
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
            }
            .padding(Theme.spacing16)
            .frame(maxWidth: .infinity, alignment: .leading)
        } else if model.visibleApps.isEmpty {
            Text(model.searchText.isEmpty ? "没有找到可卸载的第三方应用" : "没有匹配的应用")
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textTertiary(for: contrast))
                .padding(Theme.spacing16)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            ScrollView {
                LazyVStack(spacing: Theme.spacing2) {
                    ForEach(model.visibleApps) { app in
                        InstalledAppRow(
                            app: app,
                            selected: model.selectedApp?.id == app.id,
                            isHovered: hoveredAppID == app.id,
                            isEnabled: !model.isBusy,
                            onHoverChanged: { hovering in
                                if hovering {
                                    hoveredAppID = app.id
                                } else if hoveredAppID == app.id {
                                    hoveredAppID = nil
                                }
                            }
                        ) {
                            Task { await model.select(app) }
                        }
                    }
                }
                .padding(Theme.spacing8)
            }
            .scrollIndicators(.never)
            .onReliableHover { hovering in
                if !hovering { hoveredAppID = nil }
            }
            .onChange(of: model.visibleApps.count) { _, _ in
                hoveredAppID = nil
            }
        }
    }

    private func statusMessage(
        _ text: String,
        color: Color,
        @ViewBuilder icon: () -> some View
    ) -> some View {
        HStack(spacing: Theme.spacing8) {
            icon()
            Text(text)
                .font(Theme.fontCaption)
                .foregroundStyle(color)
        }
        .padding(Theme.spacing16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var railFooter: some View {
        RailFooter(
            title: "已安装第三方应用",
            countText: "共 \(model.installedApps.count) 项"
        )
    }
}

/// 单行应用：选中浅盐青、悬停浅纸面，图标与体积对齐。
private struct InstalledAppRow: View {
    let app: InstalledApp
    let selected: Bool
    let isHovered: Bool
    let isEnabled: Bool
    let onHoverChanged: (Bool) -> Void
    let onSelect: () -> Void

    @Environment(\.colorSchemeContrast) private var contrast

    private static let iconSize: CGFloat = 30

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: Theme.spacing8) {
                Image(nsImage: FileIconCache.icon(for: app.path))
                    .resizable()
                    .scaledToFit()
                    .frame(width: Self.iconSize, height: Self.iconSize)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous))
                VStack(alignment: .leading, spacing: Theme.spacing2) {
                    Text(app.name)
                        .font(Theme.fontBodyMedium)
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    HStack(spacing: Theme.spacing4) {
                        if !app.version.isEmpty {
                            Text("v\(app.version)")
                                .font(Theme.fontMicro)
                                .foregroundStyle(Theme.textTertiary(for: contrast))
                        }
                        if let badge = app.source.uninstallBadge {
                            StatusBadge(
                                title: badge,
                                foreground: Theme.accent,
                                background: Theme.accentSubtle,
                                horizontalPadding: Theme.spacing4
                            )
                        }
                    }
                }
                Spacer(minLength: Theme.spacing4)
                Text(UninstallFormat.byteCount(app.bundleBytes))
                    .font(Theme.fontCaptionMono)
                    .foregroundStyle(Theme.textSecondary)
                    .monospacedDigit()
            }
            .padding(.horizontal, Theme.spacing12)
            .padding(.vertical, Theme.spacing8)
            .listRowBackground(isSelected: selected, isHovered: isHovered && isEnabled)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .onReliableHover { hovering in onHoverChanged(hovering) }
        .accessibilityLabel("\(app.name)，\(UninstallFormat.byteCount(app.bundleBytes))")
    }
}
