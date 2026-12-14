import RinseContract
import SwiftUI

/// 首页顶部纯控制条：52pt 统一标题栏高度，左侧在 84pt 呼吸间距处放干净字标，右侧仅留年月日时分秒。
struct OverviewHeaderBar: View {
    @Environment(\.colorSchemeContrast) private var contrast
    @ObserveInjection private var inject

    let model: AppModel
    let isFullScreen: Bool

    var body: some View {
        HStack(alignment: .center, spacing: Theme.spacing12) {
            Text("RINSE")
                .font(Theme.fontAction)
                .tracking(Theme.trackingWordmark)
                .foregroundStyle(Theme.textPrimary)

            Spacer(minLength: Theme.spacing16)

            trailingStatus
        }
        .pageHeaderChrome(isFullScreen: isFullScreen)
        .overlay(alignment: .center) {
            TopNavPill(
                selection: model.route,
                isScanning: model.scanPhase == .scanning,
                isSpaceScanning: model.isSpaceScanning
            ) { route in
                switch route {
                case .overview:
                    model.openOverview()
                case .scan:
                    model.openScanResults()
                case .uninstall:
                    model.openUninstall()
                case .space:
                    model.openSpace()
                }
            }
        }
        .enableInjection()
    }

    @ViewBuilder private var trailingStatus: some View {
        if model.engineIncompatibilityMessage != nil {
            Text("内核不兼容")
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.danger)
        } else if model.statusError != nil {
            Text("读取失败")
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.danger)
        } else {
            updatedAtText
        }
    }

    private var updatedAtText: some View {
        Group {
            if let timestamp = model.statusTimestampUnix {
                let text = DisplayFormat.dateTime(unixSeconds: timestamp)
                Text(text)
                    .help("\(text) 更新")
            } else {
                Text(DisplayFormat.unavailable)
            }
        }
        .font(Theme.fontCaption)
        .foregroundStyle(Theme.textTertiary(for: contrast))
        .monospacedDigit()
    }
}
