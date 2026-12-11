import RinseContract
import SwiftUI

/// 膨胀子进程与独立后台服务：逐条确认后重置，不关闭宿主应用。
struct MemoryDrainSubprocessSection: View {
    @Bindable var model: MemoryDrainModel

    @Environment(\.colorSchemeContrast) private var contrast
    @State private var pendingTarget: SubprocessResetTarget?
    @State private var isShowingConfirmation = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spacing8) {
            VStack(alignment: .leading, spacing: Theme.spacing2) {
                Text("膨胀子进程 / 后台服务")
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textPrimary)
                Text("按 PID 重置，不会退出它所服务的应用。")
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
            }
            ForEach(model.resettableSubprocesses) { target in
                row(target)
            }
        }
        .alert("重置子进程？", isPresented: $isShowingConfirmation, presenting: pendingTarget) { target in
            Button("取消", role: .cancel) {}
            Button("重置", role: .destructive) {
                Task { await model.resetSubprocess(target) }
            }
        } message: { target in
            Text(confirmationMessage(target))
        }
    }

    private func row(_ target: SubprocessResetTarget) -> some View {
        HStack(alignment: .center, spacing: Theme.spacing8) {
            VStack(alignment: .leading, spacing: Theme.spacing2) {
                Text(target.name)
                    .font(Theme.fontBodyMedium)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                Text(metadata(target))
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                    .lineLimit(1)
            }
            Spacer(minLength: Theme.spacing8)
            Text(DisplayFormat.byteCount(target.footprintBytes))
                .font(Theme.fontCaptionMono)
                .foregroundStyle(Theme.textSecondary)
                .monospacedDigit()
            Button(model.resettingPID == target.pid ? "重置中…" : "重置") {
                pendingTarget = target
                isShowingConfirmation = true
            }
            .buttonStyle(TextButtonStyle())
            .disabled(model.resettingPID != nil)
            .accessibilityLabel("重置 \(target.name)")
        }
        .padding(.horizontal, Theme.spacing12)
        .padding(.vertical, Theme.spacing8)
        .background(
            Theme.surfaceSubtle,
            in: RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous)
        )
    }

    private func metadata(_ target: SubprocessResetTarget) -> String {
        let parent = target.parentName.map { "所属 \($0)" } ?? "独立后台服务"
        return "\(parent) · PID \(target.pid)"
    }

    private func confirmationMessage(_ target: SubprocessResetTarget) -> String {
        let scope =
            target.parentName.map { "父应用 \($0) 通常不受影响。" }
            ?? "这是独立后台服务，不会关闭其他应用。"
        return
            "将结束 \(target.name)（PID \(target.pid)，\(DisplayFormat.byteCount(target.footprintBytes))）。\(scope)未保存的子进程状态可能丢失。"
    }
}
