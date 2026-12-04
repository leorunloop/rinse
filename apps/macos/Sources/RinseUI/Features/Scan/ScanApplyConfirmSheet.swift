import RinseContract
import SwiftUI

/// 清理前的二次确认卡。
///
/// 它的第一职责不是「让用户确认」，而是**让用户在按下之前真的知道会发生什么**：
/// 按类别分组列出「这是什么、删了会怎样、多少项、多大」。
///
/// 三项硬要求：
/// 1. 绝不只报一个总数——90 项 / 71.5 GB 不构成任何有效信息；
/// 2. 谨慎项单独成块，并写明恢复代价；
/// 3. 诚实说明「移入废纸篓，不是永久删除，可以撤销」。
struct ScanApplyConfirmSheet: View {
    /// 卡片宽度：容得下一行「类别 + 项数 + 体积」与两行说明，再宽就成对话框。
    private static let sheetWidth: CGFloat = 520
    /// 整卡最大高度：超过就滚动，不让弹层顶到屏幕边缘。
    private static let sheetMaxHeight: CGFloat = 620
    /// 分类明细区最大高度：约五组的可见高度，再多交给滚动。
    private static let breakdownMaxHeight: CGFloat = 300

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dismiss) private var dismiss

    let items: [ApplyItem]
    let selectedCategory: ScanResultCategory?
    let onConfirm: () -> Void

    /// 按域汇总后的分组，顺序沿用左栏的展示顺序。
    private var groups: [Group] {
        var byCategory: [ScanResultCategory: [ApplyItem]] = [:]
        for item in items {
            byCategory[Self.category(for: item), default: []].append(item)
        }
        // 五域固定顺序在前，「其他项目」垫底。
        var ordered: [ScanResultCategory] = ScanDomain.resultOrder.map { .domain($0) }
        if byCategory[.other] != nil {
            ordered.append(.other)
        }
        return ordered.compactMap { category in
            guard let bucket = byCategory[category], !bucket.isEmpty else { return nil }
            return Group(category: category, items: bucket)
        }
    }

    private var totalBytes: UInt64 {
        items.reduce(UInt64(0)) { $0.saturatingAdding($1.bytes) }
    }

    private var cautionItems: [ApplyItem] {
        items.filter { $0.risk == .caution }
    }

    private var scopeName: String {
        selectedCategory?.title ?? "全部"
    }

    private var title: String {
        let count = DisplayFormat.groupedCount(UInt64(items.count))
        if let category = selectedCategory {
            return "将「\(category.title)」中的 \(count) 项移入废纸篓？"
        }
        return "将 \(count) 项移入废纸篓？"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spacing16) {
            headline

            if !cautionItems.isEmpty {
                cautionNotice
            }

            breakdown

            honestyNote

            actions
        }
        .padding(Theme.spacing24)
        .frame(width: Self.sheetWidth)
        .frame(maxHeight: Self.sheetMaxHeight)
        .background(Theme.surface)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("确认清理")
    }

    private var headline: some View {
        VStack(alignment: .leading, spacing: Theme.spacing6) {
            Text(title)
                .font(Theme.fontCardTitle)
                .foregroundStyle(Theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)

            Text(
                "范围：\(scopeName) · 共 \(DisplayFormat.groupedCount(UInt64(items.count))) 项 · "
                    + DisplayFormat.byteCount(totalBytes)
            )
            .font(Theme.fontCaption)
            .foregroundStyle(Theme.textTertiary(for: contrast))
            .monospacedDigit()
        }
    }

    /// 按类别分组的明细：每组都说清「是什么 + 删了会怎样」。
    private var breakdown: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.spacing12) {
                ForEach(groups) { group in
                    groupRow(group)
                }
            }
            .padding(.trailing, Theme.spacing4)
        }
        .scrollIndicators(.automatic)
        .frame(maxHeight: Self.breakdownMaxHeight)
    }

    private func groupRow(_ group: Group) -> some View {
        VStack(alignment: .leading, spacing: Theme.spacing4) {
            HStack(spacing: Theme.spacing6) {
                Image(systemName: group.category.icon)
                    .font(Theme.fontInlineIcon)
                    .foregroundStyle(group.category.color)
                    .accessibilityHidden(true)

                Text(group.category.title)
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textPrimary)

                Spacer(minLength: Theme.spacing8)

                Text(
                    "\(DisplayFormat.groupedCount(UInt64(group.items.count))) 项 · "
                        + DisplayFormat.byteCount(group.bytes)
                )
                .font(Theme.fontMicro)
                .foregroundStyle(Theme.textTertiary(for: contrast))
                .monospacedDigit()
            }

            Text(group.category.impactSummary)
                .font(Theme.fontMicro)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            Text(group.category.impactDetail)
                .font(Theme.fontMicro)
                .foregroundStyle(Theme.textTertiary(for: contrast))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(Theme.spacing8)
        .background(Theme.surfaceSubtle)
        .clipShape(RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous))
    }

    /// 谨慎项单独一块：这些移出后要手动装回来，不能混在总结里一笔带过。
    private var cautionNotice: some View {
        HStack(alignment: .top, spacing: Theme.spacing8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(Theme.fontInlineIcon)
                .foregroundStyle(Theme.caution)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: Theme.spacing4) {
                Text("含 \(DisplayFormat.groupedCount(UInt64(cautionItems.count))) 项谨慎内容")
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textPrimary)

                Text("这类内容移出后需要手动重新安装或重建（例如浏览器测试运行时、包管理器离线仓库），不会自动恢复。")
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(Theme.spacing12)
        .background(Theme.caution.opacity(Theme.tintFillOpacity))
        .clipShape(RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous))
    }

    private var honestyNote: some View {
        Text(
            "文件将移入系统废纸篓，不会永久删除；清理完成后可一键撤销，或前往废纸篓清空以释放磁盘空间。"
                + "正被应用写入的目录会自动跳过，退出相关应用后重新清理即可。"
        )
        .font(Theme.fontMicro)
        .foregroundStyle(Theme.textTertiary(for: contrast))
        .fixedSize(horizontal: false, vertical: true)
    }

    private var actions: some View {
        HStack(spacing: Theme.spacing12) {
            Spacer(minLength: 0)

            Button("取消") {
                dismiss()
            }
            .buttonStyle(CapsuleSecondaryButtonStyle())
            .keyboardShortcut(.cancelAction)

            Button("移入废纸篓") {
                dismiss()
                onConfirm()
            }
            .buttonStyle(PrimaryButtonStyle())
            .keyboardShortcut(.defaultAction)
        }
    }

    /// 把契约里的域 id 还原成界面分类；认不出的归入「其他项目」。
    private static func category(for item: ApplyItem) -> ScanResultCategory {
        ScanDomain.allCases.first { $0.id == item.categoryID }.map(ScanResultCategory.domain) ?? .other
    }

    /// 一组待清理项。
    private struct Group: Identifiable {
        let category: ScanResultCategory
        let items: [ApplyItem]

        var id: String { category.id }

        var bytes: UInt64 {
            items.reduce(UInt64(0)) { $0.saturatingAdding($1.bytes) }
        }
    }
}
