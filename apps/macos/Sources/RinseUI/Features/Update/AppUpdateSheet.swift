import SwiftUI

/// 应用内更新弹窗：展示版本对比、Release Notes、实时下载进度、SHA-256 校验与安装引导。
package struct AppUpdateSheet: View {
    @Bindable var updater: AppUpdateModel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dismiss) private var dismiss

    package init(updater: AppUpdateModel) {
        self.updater = updater
    }

    package var body: some View {
        VStack(alignment: .leading, spacing: Theme.spacing16) {
            AppUpdateSheetHeader(state: updater.state, canInstallInPlace: updater.canInstallInPlace)
            detailSection
            AppUpdateSheetActions(updater: updater, onDismiss: { dismiss() })
        }
        .padding(Theme.spacing24)
        .frame(width: Theme.updateSheetWidth)
        .background(Theme.surface)
        .animation(reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration), value: updater.state)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("软件更新")
    }

    @ViewBuilder private var detailSection: some View {
        switch updater.state {
        case .idle, .checking:
            checkingDetailView
        case .upToDate(let current, let latest):
            upToDateDetailView(current: current, latest: latest)
        case .developmentBuild(let info):
            releaseDetailView(info, showDevHint: true)
        case .available(let info):
            releaseDetailView(info, showDevHint: false)
        case .downloading(let info, let progress):
            downloadingDetailView(info: info, progress: progress)
        case .verifying(let info):
            verifyingDetailView(info: info)
        case .downloaded(let info, fileURL: let fileURL):
            downloadedDetailView(info: info, fileURL: fileURL)
        case .installing(let info, _):
            installingDetailView(info: info)
        case .failed(message: let message, release: let release):
            failedDetailView(message: message, release: release)
        }
    }

    private var checkingDetailView: some View {
        HStack(spacing: Theme.spacing12) {
            ProgressView()
                .controlSize(.small)
            Text("正在向 GitHub Releases 只读查询最新版本…")
                .font(Theme.fontBody)
                .foregroundStyle(Theme.textSecondary)
        }
        .padding(Theme.spacing12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Theme.surfaceSubtle,
            in: RoundedRectangle(cornerRadius: Theme.radiusSurface, style: .continuous)
        )
        .overlay(subtleCardStroke)
    }

    private func upToDateDetailView(current: String, latest: String) -> some View {
        VStack(alignment: .leading, spacing: Theme.spacing6) {
            HStack {
                Text("当前版本")
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textSecondary)
                Spacer()
                Text(current)
                    .font(Theme.fontCaptionMono)
                    .foregroundStyle(Theme.textPrimary)
                    .monospacedDigit()
            }
            HStack {
                Text("最新正式版")
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textSecondary)
                Spacer()
                Text(latest)
                    .font(Theme.fontCaptionMono)
                    .foregroundStyle(Theme.textPrimary)
                    .monospacedDigit()
            }
        }
        .padding(Theme.spacing12)
        .background(
            Theme.surfaceSubtle,
            in: RoundedRectangle(cornerRadius: Theme.radiusSurface, style: .continuous)
        )
        .overlay(subtleCardStroke)
    }

    private func releaseDetailView(_ info: AppUpdateReleaseInfo, showDevHint: Bool) -> some View {
        VStack(alignment: .leading, spacing: Theme.spacing12) {
            versionSummaryCard(info)
            releaseNotesBox(info.releaseNotes)
            if showDevHint {
                Text("当前处于未打包开发态，不会自动提示升级；如需使用正式发行版，可下载安装包或前往发布页。")
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                    .fixedSize(horizontal: false, vertical: true)
            } else if info.asset == nil {
                Text("该版本暂未附带适用于当前 Mac 的安装包，请前往 GitHub 发布页查看。")
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.caution)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func downloadingDetailView(
        info: AppUpdateReleaseInfo,
        progress: AppUpdateDownloadProgress
    ) -> some View {
        VStack(alignment: .leading, spacing: Theme.spacing12) {
            versionSummaryCard(info)
            VStack(alignment: .leading, spacing: Theme.spacing8) {
                if let fraction = progress.fractionCompleted {
                    ProgressView(value: fraction)
                        .progressViewStyle(.linear)
                        .tint(Theme.accent)
                } else {
                    ProgressView()
                        .progressViewStyle(.linear)
                        .tint(Theme.accent)
                }
                HStack {
                    Text(info.asset?.name ?? "安装包")
                        .font(Theme.fontMicro)
                        .foregroundStyle(Theme.textTertiary(for: contrast))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: Theme.spacing8)
                    Text(downloadReadout(progress))
                        .font(Theme.fontCaptionMono)
                        .foregroundStyle(Theme.textSecondary)
                        .monospacedDigit()
                }
            }
            .padding(Theme.spacing12)
            .background(
                Theme.surfaceSubtle,
                in: RoundedRectangle(cornerRadius: Theme.radiusSurface, style: .continuous)
            )
            .overlay(subtleCardStroke)
        }
    }

    private func verifyingDetailView(info: AppUpdateReleaseInfo) -> some View {
        VStack(alignment: .leading, spacing: Theme.spacing12) {
            versionSummaryCard(info)
            HStack(spacing: Theme.spacing12) {
                ProgressView()
                    .controlSize(.small)
                Text("正在对 \(info.asset?.name ?? "安装包") 执行 SHA-256 完整性校验…")
                    .font(Theme.fontBody)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(Theme.spacing12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                Theme.surfaceSubtle,
                in: RoundedRectangle(cornerRadius: Theme.radiusSurface, style: .continuous)
            )
            .overlay(subtleCardStroke)
        }
    }

    private func downloadedDetailView(info: AppUpdateReleaseInfo, fileURL: URL) -> some View {
        VStack(alignment: .leading, spacing: Theme.spacing12) {
            versionSummaryCard(info)
            VStack(alignment: .leading, spacing: Theme.spacing6) {
                Text("已保存至")
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                Text(DisplayFormat.abbreviatedHomePath(fileURL.path))
                    .font(Theme.fontCaptionMono)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(2)
                    .truncationMode(.middle)
            }
            .padding(Theme.spacing12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                Theme.surfaceSubtle,
                in: RoundedRectangle(cornerRadius: Theme.radiusSurface, style: .continuous)
            )
            .overlay(subtleCardStroke)

            Text(
                updater.canInstallInPlace
                    ? "点击「安装并重启」将自动替换当前应用并重启；若系统重置完全磁盘访问权限，可在系统设置中重新勾选。"
                    : "拖拽覆盖安装后，若系统重置完全磁盘访问权限，可在系统设置中重新勾选。"
            )
            .font(Theme.fontMicro)
            .foregroundStyle(Theme.textTertiary(for: contrast))
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func installingDetailView(info: AppUpdateReleaseInfo) -> some View {
        VStack(alignment: .leading, spacing: Theme.spacing12) {
            versionSummaryCard(info)
            HStack(spacing: Theme.spacing12) {
                ProgressView()
                    .controlSize(.small)
                Text("正在静默解包并校验 \(info.latestVersion)，完成后将自动重启 Rinse…")
                    .font(Theme.fontBody)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(Theme.spacing12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                Theme.surfaceSubtle,
                in: RoundedRectangle(cornerRadius: Theme.radiusSurface, style: .continuous)
            )
            .overlay(subtleCardStroke)
        }
    }

    private func failedDetailView(message: String, release: AppUpdateReleaseInfo?) -> some View {
        VStack(alignment: .leading, spacing: Theme.spacing12) {
            if let release {
                versionSummaryCard(release)
            }
            Text(message)
                .font(Theme.fontBody)
                .foregroundStyle(Theme.danger)
                .fixedSize(horizontal: false, vertical: true)
                .padding(Theme.spacing12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    Theme.danger.opacity(Theme.tintFillOpacity),
                    in: RoundedRectangle(cornerRadius: Theme.radiusSurface, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.radiusSurface, style: .continuous)
                        .strokeBorder(
                            Theme.danger.opacity(Theme.tintBorderOpacity),
                            lineWidth: Theme.hairlineWidth
                        )
                )
        }
    }

    private func versionSummaryCard(_ info: AppUpdateReleaseInfo) -> some View {
        HStack(spacing: Theme.spacing12) {
            VStack(alignment: .leading, spacing: Theme.spacing4) {
                Text("\(info.currentVersion) → \(info.latestVersion)")
                    .font(Theme.fontReadout)
                    .foregroundStyle(Theme.textPrimary)
                    .monospacedDigit()
                if let asset = info.asset {
                    Text(asset.name)
                        .font(Theme.fontMicro)
                        .foregroundStyle(Theme.textTertiary(for: contrast))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer(minLength: Theme.spacing8)
            if let asset = info.asset {
                Text(DisplayFormat.byteCount(asset.size))
                    .font(Theme.fontTableNumber)
                    .foregroundStyle(Theme.textSecondary)
                    .monospacedDigit()
            }
        }
        .padding(Theme.spacing12)
        .background(
            Theme.surfaceSubtle,
            in: RoundedRectangle(cornerRadius: Theme.radiusSurface, style: .continuous)
        )
        .overlay(subtleCardStroke)
    }

    private func releaseNotesBox(_ notes: String) -> some View {
        ScrollView {
            Text(notes)
                .font(Theme.fontBody)
                .foregroundStyle(Theme.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        }
        .frame(maxHeight: Theme.updateReleaseNotesMaxHeight)
        .padding(Theme.spacing12)
        .background(
            Theme.surfaceSubtle,
            in: RoundedRectangle(cornerRadius: Theme.radiusSurface, style: .continuous)
        )
        .overlay(subtleCardStroke)
    }

    private var subtleCardStroke: some View {
        RoundedRectangle(cornerRadius: Theme.radiusSurface, style: .continuous)
            .strokeBorder(Theme.cardBorder(for: contrast, isHovered: false), lineWidth: Theme.hairlineWidth)
    }

    private func downloadReadout(_ progress: AppUpdateDownloadProgress) -> String {
        let received = DisplayFormat.byteCount(progress.receivedBytes)
        if let expected = progress.expectedBytes {
            return "\(received) / \(DisplayFormat.byteCount(expected))"
        }
        return received
    }
}
