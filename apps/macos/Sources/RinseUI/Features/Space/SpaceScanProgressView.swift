import RinseContract
import SwiftUI

/// 空间扫描中二级子页主体：与清理页 `ScanProgressView` 同构，直接进入水线丝绸光谱舞台。
///
/// 标题、等宽计时与取消入口统一收拢至顶栏 `SpaceHeaderBar`，正文避免重复堆叠：
/// 上段复用清理页招牌水线丝绸动效，中段三列实时计数 Bento 卡与单行路径条，下段发丝线安全铭牌。
struct SpaceScanProgressView: View {
    @Bindable var space: SpaceViewModel

    @Environment(\.colorSchemeContrast) private var contrast

    private var progress: SpaceScanProgress? { space.progress }

    private var columnColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: Theme.spacing16), count: 3)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spacing20) {
            ScanFluidHorizonView(startedAt: space.scanStartedAt ?? Date())
            metricCards
            pathBar
            Spacer(minLength: 0)
            SpaceSafetyFooter(isScanning: true)
        }
    }

    // MARK: 实时计数 Bento 与单行路径条

    private var metricCards: some View {
        LazyVGrid(columns: columnColumns, spacing: Theme.spacing16) {
            metricCard("已扫描目录", DisplayFormat.groupedCount(progress?.dirsScanned ?? 0))
            metricCard("已扫描文件", DisplayFormat.groupedCount(progress?.filesScanned ?? 0))
            metricCard("已计入物理体积", DisplayFormat.byteCount(progress?.bytesScanned ?? 0))
        }
    }

    private func metricCard(_ title: String, _ value: String) -> some View {
        OverviewBentoCard(padding: Theme.spacing20) {
            VStack(alignment: .leading, spacing: Theme.spacing8) {
                Text(title)
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                Text(value)
                    .font(Theme.fontMetric)
                    .foregroundStyle(Theme.textPrimary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var pathBar: some View {
        OverviewBentoCard(padding: Theme.spacing16) {
            HStack(spacing: Theme.spacing8) {
                Image(systemName: "folder.fill")
                    .font(Theme.fontInlineIcon)
                    .foregroundStyle(Theme.accent)
                    .accessibilityHidden(true)
                Text(pathText)
                    .font(Theme.fontMicroMono)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var pathText: String {
        let path = progress?.currentPath ?? ""
        return path.isEmpty ? "准备读取目录…" : DisplayFormat.abbreviatedHomePath(path)
    }
}
