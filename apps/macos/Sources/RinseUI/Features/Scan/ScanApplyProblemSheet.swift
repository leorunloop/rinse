import RinseContract
import SwiftUI

/// 未移出/未恢复明细面板：主页面只留一行摘要，完整清单在这里安静地展开。
///
/// 不进页面正文是刻意的：十几条路径铺在结果条里会把工作台整个顶出屏幕。
/// 表格本身由 ``ApplyProblemTable`` 提供，与成功页共用同一套行高和列宽。
struct ScanApplyProblemSheet: View {
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dismiss) private var dismiss

    /// 面板标题，例如「未移出的 17 项」。
    let title: String
    /// 一句话解释为什么会这样、下一步怎么做。
    let subtitle: String
    /// 右栏表头：「占用应用 / 原因」或「原因」。
    let labelHeader: String
    /// 左栏表头，如「未移出路径」或「未恢复路径」。
    var pathTitle = "未移出路径"
    let rows: [ApplyProblemRow]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(Theme.spacing24)

            Hairline(color: Theme.borderSubtle)

            GeometryReader { proxy in
                ApplyProblemTable(rows: rows, labelHeader: labelHeader, title: pathTitle)
                    .frame(width: proxy.size.width, height: proxy.size.height)
            }
            .padding(.horizontal, Theme.spacing24)
            .padding(.top, Theme.spacing16)

            footer
                .padding(.horizontal, Theme.spacing24)
                .padding(.vertical, Theme.spacing16)
        }
        .frame(width: Layout.sheetWidth, height: Layout.sheetHeight, alignment: .top)
        .background(Theme.background)
        .onExitCommand {
            dismiss()
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: Theme.spacing4) {
            Text(title)
                .font(Theme.fontTitle)
                .foregroundStyle(Theme.textPrimary)

            Text(subtitle)
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var footer: some View {
        HStack(spacing: Theme.spacing4) {
            Spacer(minLength: 0)
            Button("完成") {
                dismiss()
            }
            .buttonStyle(CapsuleSecondaryButtonStyle())
            .keyboardShortcut(.defaultAction)
        }
    }
}

/// 面板自身的版面尺寸只在这里出现，视图里不写裸数字。
private enum Layout {
    static let sheetWidth: CGFloat = 780
    static let sheetHeight: CGFloat = 540
}
