import RinseContract
import SwiftUI

/// 顶栏第五入口「顾问」主容器：统一编排 52pt 顶栏、入口态/模型管理/诊断中/结果态切换与脱敏载荷预览。
struct AdvisorView: View {
    let model: AppModel
    @Bindable var advisor: AdvisorViewModel
    let isFullScreen: Bool
    let onOpenSettings: () -> Void
    let onExcludePath: (String) async -> Void

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isDetailPhase: Bool {
        switch advisor.phase {
        case .intro, .failed: false
        case .providers, .diagnosing, .result: true
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            AdvisorHeaderBar(
                advisor: advisor,
                isFullScreen: isFullScreen,
                onReturnToIntro: { advisor.returnToIntro() },
                onShowPayload: { advisor.isShowingPayloadSheet = true },
                onRediagnose: {
                    if let current = advisor.currentResult {
                        advisor.startDiagnosis(query: current.query, model: model)
                    }
                }
            )
            NavigationPushStage(isPushed: isDetailPhase) {
                AdvisorIntroView(
                    model: model,
                    advisor: advisor,
                    onOpenProviders: { advisor.openProvidersManager() },
                    onPreviewPayload: { advisor.isShowingPayloadSheet = true }
                )
                .pageContentFrame()
            } detail: {
                detailContent
                    .pageContentFrame()
                    .animation(Theme.pageRevealAnimation(reduceMotion: reduceMotion), value: advisor.phase)
            }
        }
        .floatingToast(
            advisor.activeToast,
            placement: AdvisorHeaderBar.showsTopNav(in: advisor.phase) ? .bottom : .topChrome,
            onDismiss: { advisor.dismissToast() }
        )
        .sheet(isPresented: $advisor.isShowingPayloadSheet) {
            AdvisorPayloadPreviewSheet(
                payloadJSON: advisor.currentResult?.redactedPayloadJSON
                    ?? advisor.buildContextPacket(from: model).prettyPrintedJSON(),
                onClose: { advisor.isShowingPayloadSheet = false }
            )
        }
    }

    @ViewBuilder private var detailContent: some View {
        switch advisor.phase {
        case .providers:
            AdvisorProvidersView(advisor: advisor)
        case .diagnosing(let query):
            diagnosingView(query: query)
        case .result(let result):
            AdvisorResultView(
                model: model,
                advisor: advisor,
                result: result,
                onExcludePath: onExcludePath
            )
        case .intro, .failed:
            EmptyView()
        }
    }

    private func diagnosingView(query: String) -> some View {
        VStack(spacing: Theme.spacing16) {
            CenteredLoadingState(
                title: "正在分析「\(query)」…",
                detail: "使用引擎：\(advisor.config.activeEngineLabel) · 仅发送脱敏摘要，不含文件内容",
                controlSize: .regular
            )
            AdvisorSafetyFooter()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// 脱敏载荷预览浮层：让用户透明核验外发或离线消费的 JSON 摘要。
private struct AdvisorPayloadPreviewSheet: View {
    private static let sheetWidth: CGFloat = 560
    private static let codeHeight: CGFloat = 320

    let payloadJSON: String
    let onClose: () -> Void

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spacing16) {
            HStack(spacing: Theme.spacing12) {
                IconBadge(
                    systemName: "lock.shield",
                    font: Theme.fontTitle,
                    size: Theme.spaceInspectorHeaderIconSize
                )
                VStack(alignment: .leading, spacing: Theme.spacing2) {
                    Text("脱敏诊断摘要预览")
                        .font(Theme.fontTitle)
                        .foregroundStyle(Theme.textPrimary)
                    Text("仅包含脱敏后的系统统计与候选路径元数据，绝不读取或上传任何文件内容")
                        .font(Theme.fontCaption)
                        .foregroundStyle(Theme.textSecondary)
                }
            }

            ScrollView {
                Text(payloadJSON)
                    .font(Theme.fontMicroMono)
                    .foregroundStyle(Theme.textPrimary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Theme.spacing12)
            }
            .frame(height: Self.codeHeight)
            .background(
                Theme.surfaceSubtle,
                in: RoundedRectangle(cornerRadius: Theme.radiusSurface, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: Theme.radiusSurface, style: .continuous)
                    .strokeBorder(Theme.border(for: contrast), lineWidth: Theme.hairlineWidth)
            }

            HStack {
                Spacer()
                Button("关闭", action: onClose)
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(Theme.spacing24)
        .frame(width: Self.sheetWidth)
        .background(Theme.surface)
    }
}
