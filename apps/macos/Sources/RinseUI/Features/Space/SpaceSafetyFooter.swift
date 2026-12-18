import SwiftUI

/// 空间页底部发丝线安全铭牌，与概览页 `SystemInfoFooter` 同一视觉规格。
///
/// 顶部一条发丝线，下方左右极淡小字：左侧恒定说明只读与安全边界，右侧按扫描状态
/// 切换「删除前逐项确认 / 随时可取消」，末尾接统一版本页脚。
struct SpaceSafetyFooter: View {
    /// 是否处于扫描中；决定右侧文案。
    var isScanning = false
    /// 是否保留默认顶部留白；由外层 `Spacer` 控距时可关闭。
    var includeTopPadding = true

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spacing12) {
            Hairline(color: Theme.borderSubtle)
            HStack(alignment: .firstTextBaseline, spacing: Theme.spacing12) {
                Text("只读扫描 · 移入废纸篓可撤销")
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: Theme.spacing8)
                Text(trailingCaption)
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                    .monospacedDigit()
                    .lineLimit(1)
            }
        }
        .padding(.top, includeTopPadding ? Theme.spaceSafetyFooterTopPadding : 0)
        .accessibilityElement(children: .combine)
    }

    private var trailingCaption: String {
        isScanning ? "随时可取消 · \(AppVersion.footerCaption)" : AppVersion.footerCaption
    }
}
