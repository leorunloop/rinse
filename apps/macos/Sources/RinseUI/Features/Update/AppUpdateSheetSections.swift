import SwiftUI

/// 应用内更新弹窗的顶部标题区与底部操作栏，拆出以保持弹窗文件简洁可读。
struct AppUpdateSheetHeader: View {
    let state: AppUpdateModel.State
    let canInstallInPlace: Bool

    var body: some View {
        HStack(alignment: .top, spacing: Theme.spacing12) {
            Image(systemName: symbolName)
                .font(Theme.fontTitle)
                .foregroundStyle(tint)
                .padding(Theme.spacing12)
                .background(
                    badgeBackground,
                    in: RoundedRectangle(cornerRadius: Theme.radiusSurface, style: .continuous)
                )
                .accessibilityHidden(true)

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
    }

    private var title: String {
        switch state {
        case .idle, .checking: "检查软件更新"
        case .upToDate: "当前已是最新版本"
        case .developmentBuild: "当前为开发版"
        case .available(let info): "发现新版本 \(info.latestVersion)"
        case .downloading(let info, _): "正在下载 \(info.latestVersion)"
        case .verifying: "正在校验安装包"
        case .downloaded(let info, _): "更新已就绪（\(info.latestVersion)）"
        case .installing(let info, _): "正在安装 \(info.latestVersion)"
        case .failed: "检查或更新失败"
        }
    }

    private var subtitle: String {
        switch state {
        case .idle, .checking: "只读查询 GitHub Releases 最新发行版，不上传本地信息。"
        case .upToDate: "无需更新，你可以继续使用当前版本。"
        case .developmentBuild(let info): "最新正式发行版为 \(info.latestVersion)。"
        case .available(let info): info.title
        case .downloading: "下载完成后将自动校验 SHA-256 摘要并存入下载目录。"
        case .verifying: "校验通过后才会保存到你的「下载」文件夹。"
        case .downloaded:
            canInstallInPlace
                ? "SHA-256 完整性校验已通过，可一键替换并自动重启。"
                : "SHA-256 完整性校验已通过，可直接打开挂载安装。"
        case .installing: "请稍候，安装完成后将自动重启新版本。"
        case .failed: "请重试操作，或直接前往 GitHub 发布页下载安装包。"
        }
    }

    private var symbolName: String {
        switch state {
        case .idle, .checking, .available, .downloading, .verifying, .installing:
            "arrow.down.circle"
        case .upToDate, .downloaded:
            "checkmark.circle.fill"
        case .developmentBuild:
            "hammer"
        case .failed:
            "exclamationmark.triangle"
        }
    }

    private var tint: Color {
        switch state {
        case .upToDate, .downloaded: Theme.safe
        case .failed: Theme.danger
        case .idle, .checking, .developmentBuild, .available, .downloading, .verifying, .installing:
            Theme.accent
        }
    }

    private var badgeBackground: Color {
        switch state {
        case .upToDate, .downloaded: Theme.safe.opacity(Theme.tintFillOpacity)
        case .failed: Theme.danger.opacity(Theme.tintFillOpacity)
        case .idle, .checking, .developmentBuild, .available, .downloading, .verifying, .installing:
            Theme.accentSubtle
        }
    }
}

/// 应用内更新弹窗的底部动作区：下载态按 Esc 仅收起弹窗，不误取消下载。
struct AppUpdateSheetActions: View {
    let updater: AppUpdateModel
    let onDismiss: () -> Void

    var body: some View {
        switch updater.state {
        case .idle, .checking:
            HStack(spacing: Theme.spacing12) {
                Spacer(minLength: 0)
                Button("关闭", action: onDismiss)
                    .buttonStyle(SecondaryButtonStyle())
                    .keyboardShortcut(.cancelAction)
            }
        case .upToDate:
            HStack(spacing: Theme.spacing12) {
                Button("重新检查") {
                    Task { await updater.checkForUpdates() }
                }
                .buttonStyle(SecondaryButtonStyle())
                Spacer(minLength: 0)
                Button("完成", action: onDismiss)
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
            }
        case .developmentBuild(let info):
            releaseActionButtons(info: info, dismissTitle: "关闭")
        case .available(let info):
            releaseActionButtons(info: info, dismissTitle: "稍后再说")
        case .downloading:
            HStack(spacing: Theme.spacing12) {
                Button("后台继续", action: onDismiss)
                    .buttonStyle(TextButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Spacer(minLength: 0)
                Button("取消下载") { updater.cancelDownload() }
                    .buttonStyle(SecondaryButtonStyle())
            }
        case .verifying:
            HStack(spacing: Theme.spacing12) {
                Button("后台继续", action: onDismiss)
                    .buttonStyle(TextButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Spacer(minLength: 0)
                Button("取消") { updater.cancelDownload() }
                    .buttonStyle(SecondaryButtonStyle())
            }
        case .downloaded:
            HStack(spacing: Theme.spacing12) {
                Button("关闭", action: onDismiss)
                    .buttonStyle(TextButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Spacer(minLength: 0)
                Button("在访达中显示") { updater.revealDownloadedPackage() }
                    .buttonStyle(SecondaryButtonStyle())
                if updater.canInstallInPlace {
                    Button("安装并重启") { updater.beginInstall() }
                        .buttonStyle(PrimaryButtonStyle())
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("打开安装包") { updater.openDownloadedPackage() }
                        .buttonStyle(PrimaryButtonStyle())
                        .keyboardShortcut(.defaultAction)
                }
            }
        case .installing:
            HStack(spacing: Theme.spacing12) {
                Spacer(minLength: 0)
                Button("正在安装…") {}
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(true)
            }
        case .failed(_, release: let release):
            HStack(spacing: Theme.spacing12) {
                Button("关闭", action: onDismiss)
                    .buttonStyle(TextButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Spacer(minLength: 0)
                Button("前往 GitHub") { updater.openReleasesPage() }
                    .buttonStyle(SecondaryButtonStyle())
                if release?.asset != nil {
                    Button("重试下载") { updater.beginDownload() }
                        .buttonStyle(PrimaryButtonStyle())
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("重试检查") {
                        Task { await updater.checkForUpdates() }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
                }
            }
        }
    }

    private func releaseActionButtons(info: AppUpdateReleaseInfo, dismissTitle: String) -> some View {
        HStack(spacing: Theme.spacing12) {
            Button(dismissTitle, action: onDismiss)
                .buttonStyle(TextButtonStyle())
                .keyboardShortcut(.cancelAction)
            Spacer(minLength: 0)
            if let asset = info.asset {
                Button("前往 GitHub") { updater.openReleasesPage() }
                    .buttonStyle(SecondaryButtonStyle())
                Button("下载安装包（\(DisplayFormat.byteCount(asset.size))）") {
                    updater.beginDownload()
                }
                .buttonStyle(PrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
            } else {
                Button("前往 GitHub") { updater.openReleasesPage() }
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
            }
        }
    }
}
