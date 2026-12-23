import RinseContract
import SwiftUI

/// 空间扫描中二级子页主体：水线丝绸光谱舞台 + 三张比例饱满的计数 Bento 卡 + 单行路径卡 + 底部安全铭牌。
struct SpaceScanProgressView: View {
    @Bindable var space: SpaceViewModel

    @Environment(\.colorSchemeContrast) private var contrast

    private static let cardMinHeight: CGFloat = 118

    private var progress: SpaceScanProgress? { space.progress }

    private var hasProgress: Bool { progress != nil }

    private var columnColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: Theme.spacing16), count: 3)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spacing16) {
            Spacer(minLength: 0)
            ScanFluidHorizonView(startedAt: space.scanStartedAt ?? Date())
            Spacer(minLength: 0)
            metricCards
            pathBar
            SpaceSafetyFooter(isScanning: true)
        }
    }

    // MARK: 实时计数 Bento 与单行路径条

    private var metricCards: some View {
        LazyVGrid(columns: columnColumns, spacing: Theme.spacing16) {
            metricCard(
                title: "已扫描目录",
                value: progress.map { DisplayFormat.groupedCount($0.dirsScanned) }
                    ?? DisplayFormat.unavailable,
                icon: "folder"
            )
            metricCard(
                title: "已扫描文件",
                value: progress.map { DisplayFormat.groupedCount($0.filesScanned) }
                    ?? DisplayFormat.unavailable,
                icon: "doc"
            )
            metricCard(
                title: "已计入物理体积",
                value: progress.map { DisplayFormat.byteCount($0.bytesScanned) }
                    ?? DisplayFormat.unavailable,
                icon: "internaldrive"
            )
        }
    }

    private func metricCard(title: String, value: String, icon: String) -> some View {
        BentoCard(padding: Theme.spacing20, isInteractive: false) {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Spacer(minLength: 0)
                    Image(systemName: icon)
                        .font(Theme.fontCardIcon)
                        .foregroundStyle(Theme.accent)
                        .accessibilityHidden(true)
                }

                Spacer(minLength: Theme.spacing16)

                VStack(alignment: .leading, spacing: Theme.spacing4) {
                    Text(title)
                        .font(Theme.fontMicro)
                        .foregroundStyle(Theme.textTertiary(for: contrast))
                    Text(value)
                        .font(Theme.fontMetric)
                        .foregroundStyle(hasProgress ? Theme.textPrimary : Theme.textTertiary(for: contrast))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
            }
            .frame(maxWidth: .infinity, minHeight: Self.cardMinHeight - Theme.spacing20 * 2, alignment: .leading)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var pathBar: some View {
        BentoCard(padding: Theme.spacing16, isInteractive: false) {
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
