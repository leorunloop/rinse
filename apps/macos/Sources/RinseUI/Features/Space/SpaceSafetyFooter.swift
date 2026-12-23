import SwiftUI

/// 空间页底部发丝线安全铭牌，与概览页 `SystemInfoFooter` 同一视觉规格。
struct SpaceSafetyFooter: View {
    /// 是否处于扫描中；扫描态精简底栏信息。
    var isScanning = false
    /// 是否保留默认顶部留白；由外层 `Spacer` 控距时可关闭。
    var includeTopPadding = true

    var body: some View {
        SafetyFooter(
            leadingCaption: isScanning ? "仅统计分析，不会改动任何文件" : "仅统计分析 · 移入废纸篓可撤销",
            showsVersion: !isScanning,
            topPadding: includeTopPadding ? Theme.spaceSafetyFooterTopPadding : 0
        )
    }
}
