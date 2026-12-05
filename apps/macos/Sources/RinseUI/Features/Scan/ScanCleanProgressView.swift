import RinseContract
import SwiftUI

/// 清理进行中的整页舞台：复用扫描页的水线丝绸动效，明确告诉用户「正在移入废纸篓」。
///
/// 内核的 `apply` 是一次阻塞调用，没有逐条进度可拿；用不确定进度的水线动画表达「正在进行」，
/// 同时把本次条目数与体积固定展示出来，避免用户面对一个没有信息量的转圈。
struct ScanCleanProgressView: View {
    @Environment(\.colorSchemeContrast) private var contrast

    let itemCount: Int
    let bytes: UInt64
    let startedAt: Date

    var body: some View {
        VStack(spacing: Theme.spacing24) {
            ScanFluidHorizonView(startedAt: startedAt)

            VStack(spacing: Theme.spacing8) {
                Text("正在移入系统废纸篓")
                    .font(Theme.fontTitle)
                    .foregroundStyle(Theme.textPrimary)

                if itemCount > 0 {
                    HStack(spacing: Theme.spacing4) {
                        Text("\(itemCount) 项")
                        Text("·")
                        Text("约 \(DisplayFormat.byteCount(bytes))")
                    }
                    .font(Theme.fontReadout)
                    .foregroundStyle(Theme.accent)
                    .monospacedDigit()
                }

                Text("不会永久删除，完成后可随时撤销")
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
            }
            .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilitySummary)
    }

    private var accessibilitySummary: String {
        if itemCount > 0 {
            return "正在清理 \(itemCount) 项，约 \(DisplayFormat.byteCount(bytes))，文件将移入系统废纸篓，不会永久删除"
        }
        return "正在清理，文件将移入系统废纸篓，不会永久删除"
    }
}
