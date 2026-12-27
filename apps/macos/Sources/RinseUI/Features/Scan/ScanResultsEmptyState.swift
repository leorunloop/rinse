import RinseContract
import SwiftUI

/// 扫描结果页右侧列表在各视角（建议清理 / 全部发现 / 已过滤）下的空态说明与一键切换入口。
struct ScanResultsEmptyState: View {
    @Environment(\.colorSchemeContrast) private var contrast

    let tab: ScanResultTab
    let selectedCategory: ScanResultCategory?
    let scan: CompletedScan
    let allCategoryCount: Int
    var supplementingDomain: ScanDomain? = nil
    var supplementScanError: String? = nil
    var isBusy = false
    let onSwitchTab: (ScanResultTab) -> Void
    var onScanDomain: (ScanDomain) -> Void = { _ in }

    var body: some View {
        content
    }

    @ViewBuilder
    private var content: some View {
        if let category = selectedCategory {
            categoryEmptyState(for: category)
        } else {
            globalEmptyState
        }
    }

    @ViewBuilder
    private func categoryEmptyState(for category: ScanResultCategory) -> some View {
        let countText = DisplayFormat.groupedCount(UInt64(allCategoryCount))

        if !scan.includes(category), case .domain(let domain) = category {
            unscannedDomainView(category: category, domain: domain)
        } else if tab == .selected, allCategoryCount > 0 {
            CenteredMessage(
                title: "\(category.title)暂无建议清理项",
                detail: "全部发现中包含 \(countText) 项扫描结果，可切换视角查看风险或过滤原因。"
            ) {
                domainIcon(category, color: Theme.textTertiary(for: contrast))
            } accessory: {
                Button("查看全部发现") {
                    onSwitchTab(.all)
                }
                .buttonStyle(SecondaryButtonStyle())
                .padding(.top, Theme.spacing4)
            }
        } else if tab == .skipped, allCategoryCount > 0 {
            CenteredMessage(
                title: "\(category.title)下暂无已过滤项",
                detail: "\(category.title)下发现的 \(countText) 项均已纳入建议清理。"
            ) {
                domainIcon(category, color: Theme.accent)
            } accessory: {
                Button("查看建议清理") {
                    onSwitchTab(.selected)
                }
                .buttonStyle(SecondaryButtonStyle())
                .padding(.top, Theme.spacing4)
            }
        } else if tab == .skipped {
            CenteredMessage(
                title: "\(category.title)下暂无已过滤项",
                detail: "当前范围内未发现被规则过滤的项目。"
            ) {
                domainIcon(category, color: Theme.accent)
            }
        } else {
            CenteredMessage(
                title: "\(category.title)下暂无发现",
                detail: "当前范围内未发现可清理或待处理的项目。"
            ) {
                domainIcon(category, color: Theme.accent)
            }
        }
    }

    @ViewBuilder
    private var globalEmptyState: some View {
        switch tab {
        case .selected:
            CenteredMessage(
                title: "暂无建议清理项目",
                detail: "可切换到「全部发现」或「已过滤」查看详情。"
            ) {
                trayIcon
            } accessory: {
                if !scan.plan.findings.isEmpty {
                    Button("查看全部发现") {
                        onSwitchTab(.all)
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .padding(.top, Theme.spacing4)
                }
            }
        case .all:
            CenteredMessage(
                title: "很清爽，未发现可清理项目",
                detail: "当前扫描范围内未发现可清理的缓存、日志或残留。"
            ) {
                trayIcon
            }
        case .skipped:
            CenteredMessage(
                title: "没有被过滤的项目",
                detail: "当前扫描发现的项目均已纳入建议清理。"
            ) {
                Image(systemName: "checkmark.circle")
                    .font(Theme.fontMessageIcon)
                    .foregroundStyle(Theme.accent)
                    .accessibilityHidden(true)
            }
        }
    }

    private var trayIcon: some View {
        Image(systemName: "tray")
            .font(Theme.fontMessageIcon)
            .foregroundStyle(Theme.textTertiary(for: contrast))
            .accessibilityHidden(true)
    }

    private func domainIcon(_ category: ScanResultCategory, color: Color) -> some View {
        Image(systemName: category.icon)
            .font(Theme.fontMessageIcon)
            .foregroundStyle(color)
            .accessibilityHidden(true)
    }

    private func unscannedDomainView(category: ScanResultCategory, domain: ScanDomain) -> some View {
        let isScanningThis = (supplementingDomain == domain)
        let scopeTags =
            category.scope
            .components(separatedBy: " · ")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        return VStack(spacing: Theme.spacing16) {
            RoundedRectangle(cornerRadius: Theme.radiusSurface, style: .continuous)
                .fill(Theme.railSelectedFill)
                .frame(width: 48, height: 48)
                .overlay {
                    Image(systemName: category.icon)
                        .font(Theme.fontMessageIcon)
                        .foregroundStyle(Theme.accent)
                }
                .accessibilityHidden(true)

            VStack(spacing: Theme.spacing8) {
                Text(category.shortLabel)
                    .font(Theme.fontCardTitle)
                    .foregroundStyle(Theme.textPrimary)

                if !scopeTags.isEmpty {
                    HStack(spacing: Theme.spacing6) {
                        ForEach(scopeTags, id: \.self) { tag in
                            Text(tag)
                                .font(Theme.fontMicro)
                                .foregroundStyle(Theme.textSecondary)
                                .padding(.horizontal, Theme.spacing8)
                                .padding(.vertical, 3)
                                .background(Theme.surfaceRaised)
                                .overlay {
                                    Capsule()
                                        .strokeBorder(Theme.borderSubtle, lineWidth: 1)
                                }
                                .clipShape(Capsule())
                        }
                    }
                }
            }

            VStack(spacing: Theme.spacing8) {
                if isScanningThis {
                    HStack(spacing: Theme.spacing8) {
                        ProgressView()
                            .controlSize(.small)
                        Text("正在扫描\(category.shortLabel)…")
                            .font(Theme.fontCaption)
                            .foregroundStyle(Theme.accent)
                    }
                } else {
                    Button("开始扫描") {
                        onScanDomain(domain)
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(isBusy || supplementingDomain != nil)
                }

                if let supplementScanError, !isScanningThis {
                    Text(supplementScanError)
                        .font(Theme.fontMicro)
                        .foregroundStyle(Theme.danger)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.top, Theme.spacing4)
        }
        .frame(maxWidth: 320)
        .padding(.horizontal, Theme.spacing24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
