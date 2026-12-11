import RinseContract
import SwiftUI

/// 内存释放结果：诚实前后对比与逐条退出结果。
struct MemoryDrainResultView: View {
    let result: MemoryDrainResult
    let onRecheck: () -> Void
    let onDone: () -> Void
    let onActivate: (DrainExitOutcome) -> Void

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.spacing16) {
                summary
                if !result.outcomes.isEmpty {
                    outcomes
                }
            }
            .padding(Theme.spacing20)
        }
        .scrollIndicators(.automatic)
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: Theme.spacing12) {
                Spacer()
                Button("重新检查", action: onRecheck)
                    .buttonStyle(SecondaryButtonStyle())
                Button("完成", action: onDone)
                    .buttonStyle(PrimaryButtonStyle())
            }
            .padding(.horizontal, Theme.spacing20)
            .padding(.vertical, Theme.spacing12)
            .background(Theme.surfaceSubtle)
        }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: Theme.spacing8) {
            Text(resultTitle)
                .font(Theme.fontTitle)
                .foregroundStyle(Theme.textPrimary)
            Text(usedSummary)
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textSecondary)
                .monospacedDigit()
            Text(compressedSummary)
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textSecondary)
                .monospacedDigit()
            if let status = result.cacheReclaimStatus {
                Text(fileCacheSummary)
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textSecondary)
                    .monospacedDigit()
                Text(cacheStatusText(status))
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("内存压力：\(result.before.pressure.label) → \(result.after.pressure.label)")
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textSecondary)
            if result.freedUsedBytes == 0,
                !(result.outcomes.isEmpty && result.cacheReclaimStatus == .cancelled)
            {
                Text("已用内存没有下降，或只是正常波动；Rinse 不会把文件缓存说成释放量。")
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(Theme.spacing12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surfaceSubtle, in: RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous))
    }

    private var usedSummary: String {
        let before = DisplayFormat.byteCount(result.before.usedBytes)
        let after = DisplayFormat.byteCount(result.after.usedBytes)
        if result.freedUsedBytes > 0 {
            return "已用内存 \(before) → \(after)（释放 \(DisplayFormat.byteCount(result.freedUsedBytes))）"
        }
        if result.usedDeltaBytes < 0 {
            return "已用内存 \(before) → \(after)（波动 +\(DisplayFormat.byteCount(UInt64(-result.usedDeltaBytes)))）"
        }
        return "已用内存 \(before) → \(after)（基本持平）"
    }

    private var resultTitle: String {
        if !result.outcomes.isEmpty {
            return "释放完成"
        }
        guard let status = result.cacheReclaimStatus else {
            return "释放完成"
        }
        switch status {
        case .cancelled:
            return "已取消缓存回收"
        case .failed(_):
            return "缓存回收未完成"
        case .succeeded:
            return "缓存回收完成"
        }
    }

    private var compressedSummary: String {
        let before = DisplayFormat.byteCount(result.before.compressedBytes)
        let after = DisplayFormat.byteCount(result.after.compressedBytes)
        if result.compressedDeltaBytes > 0 {
            return "压缩内存 \(before) → \(after)（减少 \(DisplayFormat.byteCount(UInt64(result.compressedDeltaBytes)))）"
        }
        if result.compressedDeltaBytes < 0 {
            return "压缩内存 \(before) → \(after)（增加 \(DisplayFormat.byteCount(UInt64(-result.compressedDeltaBytes)))）"
        }
        return "压缩内存 \(before) → \(after)（基本持平）"
    }

    private var fileCacheSummary: String {
        let before = DisplayFormat.byteCount(result.before.fileCacheBytes)
        let after = DisplayFormat.byteCount(result.after.fileCacheBytes)
        if result.fileCacheDeltaBytes > 0 {
            return
                "文件缓存 \(before) → \(after)（回收 \(DisplayFormat.byteCount(UInt64(result.fileCacheDeltaBytes)))）"
        }
        if result.fileCacheDeltaBytes < 0 {
            return
                "文件缓存 \(before) → \(after)（增加 \(DisplayFormat.byteCount(UInt64(-result.fileCacheDeltaBytes)))）"
        }
        return "文件缓存 \(before) → \(after)（基本持平）"
    }

    private func cacheStatusText(_ status: SystemCacheReclaimStatus) -> String {
        switch status {
        case .succeeded: "系统缓存回收已完成"
        case .cancelled: "已取消管理员授权，未清理文件缓存"
        case .failed(let reason): "系统缓存回收失败：\(reason)"
        }
    }

    private var outcomes: some View {
        VStack(alignment: .leading, spacing: Theme.spacing8) {
            Text("逐条结果")
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textPrimary)
            ForEach(result.outcomes) { outcome in
                HStack(alignment: .center, spacing: Theme.spacing8) {
                    statusIcon(outcome.status)
                    VStack(alignment: .leading, spacing: Theme.spacing2) {
                        Text(outcome.name)
                            .font(Theme.fontBodyMedium)
                            .foregroundStyle(Theme.textPrimary)
                        Text(statusText(outcome.status))
                            .font(Theme.fontMicro)
                            .foregroundStyle(Theme.textTertiary(for: contrast))
                    }
                    Spacer(minLength: Theme.spacing8)
                    Text(DisplayFormat.byteCount(outcome.footprintBytes))
                        .font(Theme.fontCaptionMono)
                        .foregroundStyle(Theme.textSecondary)
                        .monospacedDigit()
                    if case .waitingForSave = outcome.status {
                        Button("切过去查看") { onActivate(outcome) }
                            .buttonStyle(TextButtonStyle())
                    }
                }
                .padding(.horizontal, Theme.spacing12)
                .padding(.vertical, Theme.spacing8)
                .background(
                    Theme.surfaceSubtle, in: RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous))
            }
        }
    }

    @ViewBuilder private func statusIcon(_ status: DrainExitStatus) -> some View {
        switch status {
        case .exited, .alreadyExited:
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(Theme.safe)
        case .waitingForSave:
            Image(systemName: "exclamationmark.circle.fill")
                .foregroundStyle(Theme.caution)
        case .failed:
            Image(systemName: "xmark.circle.fill")
                .foregroundStyle(Theme.danger)
        }
    }

    private func statusText(_ status: DrainExitStatus) -> String {
        switch status {
        case .exited: "已退出"
        case .alreadyExited: "已提前退出"
        case .waitingForSave: "等待保存，已跳过"
        case .failed(let reason): "退出失败：\(reason)"
        }
    }
}
