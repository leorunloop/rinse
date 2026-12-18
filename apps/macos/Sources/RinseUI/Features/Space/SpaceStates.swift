import SwiftUI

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
