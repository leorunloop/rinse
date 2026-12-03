import RinseContract
import SwiftUI

/// 扫描结果页右侧列表在各视角（建议清理 / 全部发现 / 已过滤）下的空态说明与一键切换入口。
struct ScanResultsEmptyState: View {
    @Environment(\.colorSchemeContrast) private var contrast

    let tab: ScanResultTab
    let selectedCategory: ScanResultCategory?
    let scan: CompletedScan
    let allCategoryCount: Int
    let onSwitchTab: (ScanResultTab) -> Void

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

        if !category.participates(in: scan.plan.panel) {
            CenteredMessage(
                title: "本次未检查\(category.title)",
                detail: "当前空间充足，默认快速扫描策略暂未遍历该类目录；点击左侧其他域可查看明细。"
            ) {
                domainIcon(category, color: Theme.textTertiary(for: contrast))
            }
        } else if tab == .selected, allCategoryCount > 0 {
            CenteredMessage(
                title: "\(category.title)暂无建议清理项",
                detail: "全部发现中包含 \(countText) 项扫描结果，可切换视角查看风险或过滤原因。"
            ) {
                domainIcon(category, color: Theme.textTertiary(for: contrast))
            } accessory: {
                Button("查看全部发现中的 \(countText) 项") {
                    onSwitchTab(.all)
                }
                .buttonStyle(GhostButtonStyle())
                .padding(.top, Theme.spacing4)
            }
        } else if tab == .skipped, allCategoryCount > 0 {
            CenteredMessage(
                title: "\(category.title)下暂无已过滤项",
                detail: "\(category.title)下发现的 \(countText) 项均已纳入建议清理。"
            ) {
                domainIcon(category, color: Theme.accent)
            } accessory: {
                Button("查看建议清理中的 \(countText) 项") {
                    onSwitchTab(.selected)
                }
                .buttonStyle(GhostButtonStyle())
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
                    .buttonStyle(GhostButtonStyle())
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
}
