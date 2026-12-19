import SwiftUI

/// 空间页底部发丝线安全铭牌，与概览页 `SystemInfoFooter` 同一视觉规格。
///
/// 扫描中仅保留一句安心提示（不改动文件），隐藏冗余版本号与取消提示；
/// 入口页与结果页在左侧说明安全边界，右侧保留统一版本页脚。
struct SpaceSafetyFooter: View {
    /// 是否处于扫描中；扫描态精简底栏信息。
    var isScanning = false
    /// 是否保留默认顶部留白；由外层 `Spacer` 控距时可关闭。
    var includeTopPadding = true

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spacing12) {
            Hairline(color: Theme.borderSubtle)
            HStack(alignment: .firstTextBaseline, spacing: Theme.spacing12) {
                Text(leadingCaption)
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: Theme.spacing8)
                if !isScanning {
                    Text(AppVersion.footerCaption)
                        .font(Theme.fontMicro)
                        .foregroundStyle(Theme.textTertiary(for: contrast))
                        .monospacedDigit()
                        .lineLimit(1)
                }
            }
        }
        .padding(.top, includeTopPadding ? Theme.spaceSafetyFooterTopPadding : 0)
        .accessibilityElement(children: .combine)
    }

    private var leadingCaption: String {
        isScanning ? "仅统计分析，不会改动任何文件" : "仅统计分析 · 移入废纸篓可撤销"
    }
}
