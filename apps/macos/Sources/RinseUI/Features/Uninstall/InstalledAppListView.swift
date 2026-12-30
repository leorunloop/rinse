import AppKit
import RinseContract
import SwiftUI

/// 应用列表左栏：纯粹的陶瓷浮卡，搜索/排序同行，列表与页脚用发丝线分隔。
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
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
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
                            availableUpdateVersion: model.softwareUpdates.availableUpdate(for: app.bundleID)?
                                .targetVersion,
                            selected: model.selectedApp?.id == app.id,
                            isHovered: hoveredAppID == app.id,
                            isEnabled: !model.isBusy,
                            onHoverChanged: { hoveredAppID.updateHover(app.id, isHovered: $0) }
                        ) {
                            Task { await model.select(app) }
                        }
                    }
                }
                .padding(.horizontal, Theme.spacing8)
                .padding(.top, Theme.spacing8)
                .padding(.bottom, Theme.spacing16)
            }
            .scrollIndicators(.never)
            .bottomFadeOverlay()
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
        let updateCount = model.softwareUpdates.visibleItems.count
        let orphanCount = model.orphanGroupCount
        return VStack(spacing: 0) {
            Hairline(color: Theme.borderSubtle)
            HStack(spacing: Theme.spacing8) {
                PanelFooterButton(
                    icon: "arrow.triangle.2.circlepath",
                    title: "软件更新",
                    showsDot: updateCount > 0
                ) {
                    model.mode = .updates
                }
                .help(updateCount > 0 ? "查看 \(updateCount) 项可用更新" : "检查软件更新")
                .accessibilityLabel(updateCount > 0 ? "软件更新，\(updateCount) 项可更新" : "软件更新")

                PanelFooterButton(
                    icon: "folder.badge.minus",
                    title: "孤立残留",
                    count: orphanCount > 0 ? orphanCount : nil
                ) {
                    model.mode = .orphans
                }
                .help(orphanCount > 0 ? "查看 \(orphanCount) 组孤立残留" : "扫描孤立残留")
                .accessibilityLabel(orphanCount > 0 ? "孤立残留，共 \(orphanCount) 组" : "孤立残留")
            }
            .padding(.horizontal, Theme.spacing12)
            .padding(.vertical, Theme.spacing12)
        }
    }
}

/// 单行应用：选中浅盐青、悬停浅纸面，图标与体积对齐。
private struct InstalledAppRow: View {
    let app: InstalledApp
    /// 已检出的新版本；仅在未被跳过且尚未升级时非空。
    let availableUpdateVersion: String?
    let selected: Bool
    let isHovered: Bool
    let isEnabled: Bool
    let onHoverChanged: (Bool) -> Void
    let onSelect: () -> Void

    @Environment(\.colorSchemeContrast) private var contrast

    private static let iconSize: CGFloat = 30

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: Theme.spacing12) {
                FileIconView(
                    path: app.path,
                    size: Self.iconSize,
                    cornerRadius: Theme.radiusChip
                )
                VStack(alignment: .leading, spacing: Theme.spacing2) {
                    HStack(spacing: Theme.spacing4) {
                        Text(app.name)
                            .font(Theme.fontBodyMedium)
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(1)
                        if let availableUpdateVersion {
                            StatusDot(color: Theme.accent, diameter: 6)
                                .help("发现新版本 \(availableUpdateVersion)")
                                .accessibilityHidden(true)
                        }
                    }
                    if !subtitle.isEmpty {
                        Text(subtitle)
                            .font(Theme.fontMicro)
                            .foregroundStyle(Theme.textTertiary(for: contrast))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(UninstallFormat.byteCount(app.bundleBytes))
                    .font(Theme.fontCaptionMono)
                    .foregroundStyle(Theme.textSecondary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize()
            }
            .padding(.horizontal, Theme.spacing12)
            .padding(.vertical, Theme.spacing8)
            .listRowBackground(isSelected: selected, isHovered: isHovered && isEnabled)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .onReliableHover(perform: onHoverChanged)
        .accessibilityLabel("\(app.name)，\(UninstallFormat.byteCount(app.bundleBytes))")
    }

    private var subtitle: String {
        var parts: [String] = []
        if !app.version.isEmpty {
            parts.append("v\(app.version)")
        }
        if let badge = app.source.uninstallBadge {
            parts.append(badge)
        }
        return parts.joined(separator: " · ")
    }
}
