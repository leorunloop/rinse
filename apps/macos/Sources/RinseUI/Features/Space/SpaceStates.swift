import RinseContract
import SwiftUI

/// 首次进入空间页的引导卡。
struct SpaceIntroView: View {
    let onHome: () -> Void
    let onChoose: () -> Void

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(spacing: Theme.spacing16) {
            Spacer(minLength: Theme.spacing32)
            VStack(spacing: Theme.spacing16) {
                Image(systemName: "externaldrive")
                    .font(Theme.fontMessageIcon)
                    .foregroundStyle(Theme.accent)
                Text("看清磁盘，再决定删什么")
                    .font(Theme.fontTitle)
                    .foregroundStyle(Theme.textPrimary)
                Text("Rinse 先只读扫描目录与文件占用，再由你确认把选中项移入废纸篓。先看空间去了哪里，再决定下一步。")
                    .font(Theme.fontBody)
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: Theme.spacing12) {
                    Button("开始扫描主目录", action: onHome)
                        .buttonStyle(PrimaryButtonStyle())
                    Button("选择其他目录…", action: onChoose)
                        .buttonStyle(SecondaryButtonStyle())
                }
                Text("扫描只读取元数据，不会跟随符号链接，也不会读取文件内容。")
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
            }
            .padding(Theme.spacing32)
            .frame(maxWidth: Theme.spaceIntroCardMaxWidth)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radiusCard))
            .overlay {
                RoundedRectangle(cornerRadius: Theme.radiusCard)
                    .strokeBorder(Theme.cardBorder(for: contrast, isHovered: false))
            }
            .shadow(
                color: Theme.cardShadow,
                radius: Theme.cardShadowRadius,
                x: 0,
                y: Theme.cardShadowY
            )
            Spacer(minLength: Theme.spacing32)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// 扫描进度卡：计时、已扫目录/文件/体积、扫光条与取消。
struct SpaceScanProgressView: View {
    let space: SpaceViewModel
    let onCancel: () -> Void

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var progress: SpaceScanProgress {
        space.progress
            ?? SpaceScanProgress(
                dirsScanned: 0,
                filesScanned: 0,
                bytesScanned: 0,
                currentPath: "",
                elapsedMs: 0,
                inaccessibleDirCount: 0
            )
    }

    var body: some View {
        VStack(spacing: Theme.spacing20) {
            Spacer(minLength: Theme.spacing32)
            VStack(alignment: .leading, spacing: Theme.spacing16) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: Theme.spacing4) {
                        Text("正在读取空间")
                            .font(Theme.fontTitle)
                            .foregroundStyle(Theme.textPrimary)
                        Text("只读扫描，不会移动任何文件")
                            .font(Theme.fontCaption)
                            .foregroundStyle(Theme.textTertiary(for: contrast))
                    }
                    Spacer()
                    Text(DisplayFormat.seconds(milliseconds: progress.elapsedMs))
                        .font(Theme.fontReadout)
                        .foregroundStyle(Theme.textSecondary)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                }

                SpaceScanShimmer(reduceMotion: reduceMotion)

                HStack(spacing: Theme.spacing20) {
                    metric("目录", DisplayFormat.groupedCount(progress.dirsScanned))
                    metric("文件", DisplayFormat.groupedCount(progress.filesScanned))
                    metric("已计入体积", DisplayFormat.byteCount(progress.bytesScanned))
                }

                HStack(spacing: Theme.spacing8) {
                    Image(systemName: "folder")
                        .font(Theme.fontMicro)
                    Text(progress.currentPath.isEmpty ? "正在准备目录…" : progress.currentPath)
                        .font(Theme.fontMicro)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button("取消", action: onCancel)
                        .buttonStyle(SecondaryButtonStyle())
                }
                .foregroundStyle(Theme.textTertiary(for: contrast))
            }
            .padding(Theme.spacing24)
            .frame(maxWidth: Theme.spaceProgressCardMaxWidth)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radiusCard))
            .overlay {
                RoundedRectangle(cornerRadius: Theme.radiusCard)
                    .strokeBorder(Theme.cardBorder(for: contrast, isHovered: false))
            }
            .shadow(
                color: Theme.cardShadow,
                radius: Theme.cardShadowRadius,
                x: 0,
                y: Theme.cardShadowY
            )
            Spacer(minLength: Theme.spacing32)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func metric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: Theme.spacing2) {
            Text(value)
                .font(Theme.fontCardTitle)
                .foregroundStyle(Theme.textPrimary)
                .monospacedDigit()
            Text(title)
                .font(Theme.fontMicro)
                .foregroundStyle(Theme.textTertiary(for: contrast))
        }
    }
}

/// 扫描页的柔和海盐青扫光条。
private struct SpaceScanShimmer: View {
    let reduceMotion: Bool
    @State private var isSweeping = false

    private static let height: CGFloat = 4

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Theme.surfaceRaised)
                if !reduceMotion {
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [
                                    Theme.accent.opacity(0),
                                    Theme.accent.opacity(Theme.spaceShimmerOpacity),
                                    Theme.accent.opacity(0),
                                ],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: proxy.size.width * Theme.spaceShimmerWidthRatio)
                        .offset(x: isSweeping ? proxy.size.width : -proxy.size.width)
                }
            }
        }
        .frame(height: Self.height)
        .clipShape(Capsule())
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.linear(duration: Theme.shimmerDuration).repeatForever(autoreverses: false)) {
                isSweeping = true
            }
        }
    }
}

/// 扫描失败卡。
struct SpaceFailureView: View {
    let message: String
    let onRetry: () -> Void
    let onReset: () -> Void

    var body: some View {
        CenteredMessage(
            title: "空间扫描没有完成",
            detail: message
        ) {
            Image(systemName: "exclamationmark.triangle")
                .font(Theme.fontMessageIcon)
                .foregroundStyle(Theme.caution)
        } accessory: {
            HStack(spacing: Theme.spacing12) {
                Button("重试", action: onRetry)
                    .buttonStyle(PrimaryButtonStyle())
                Button("重新选择范围", action: onReset)
                    .buttonStyle(SecondaryButtonStyle())
            }
            .padding(.top, Theme.spacing8)
        }
    }
}

/// 结果区空态，允许放宽门槛或重试当前视角。
struct SpaceEmptyView: View {
    let title: String
    let detail: String
    let canRelax: Bool
    let onRelax: () -> Void
    let onRetry: () -> Void

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(spacing: Theme.spacing12) {
            Image(systemName: "tray")
                .font(Theme.fontMessageIcon)
                .foregroundStyle(Theme.textTertiary(for: contrast))
            Text(title)
                .font(Theme.fontCardTitle)
                .foregroundStyle(Theme.textPrimary)
            Text(detail)
                .font(Theme.fontBody)
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
            HStack(spacing: Theme.spacing12) {
                if canRelax {
                    Button("放宽门槛", action: onRelax)
                        .buttonStyle(PrimaryButtonStyle())
                }
                Button("重试", action: onRetry)
                    .buttonStyle(SecondaryButtonStyle())
            }
            .padding(.top, Theme.spacing4)
        }
        .frame(maxWidth: .infinity)
        .padding(Theme.spacing32)
    }
}
