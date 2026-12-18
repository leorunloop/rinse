import RinseContract
import SwiftUI

/// 重复文件视角：进度、空态、失败态与结果组列表。
struct SpaceDuplicatesView: View {
    @Bindable var space: SpaceViewModel
    let onExclude: (SpaceEntry) -> Void

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if let snapshot = space.duplicateSnapshot {
                switch snapshot.status {
                case .idle, .scanning, .unknown:
                    scanningStage(snapshot)
                case .failed:
                    messageCard(
                        title: "查重没有完成",
                        detail: snapshot.error ?? "文件内容读取失败，请稍后重试。",
                        primary: "重新查找",
                        action: { Task { await space.recheckDuplicates() } }
                    )
                case .cancelled:
                    messageCard(
                        title: "已停止查重",
                        detail: "已完成的中间结果没有写入，重新查找会从体积分组开始。",
                        primary: "重新查找",
                        action: { Task { await space.recheckDuplicates() } }
                    )
                case .completed:
                    if let page = snapshot.page, !page.groups.isEmpty {
                        resultContent(page)
                    } else {
                        emptyContent
                    }
                }
            } else {
                scanningStage(nil)
            }
        }
        .animation(
            reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration),
            value: space.duplicateSnapshot?.status
        )
    }

    /// 查重进行中：与空间扫描态同源的开放式水线丝绸舞台，不使用居中白卡。
    private func scanningStage(_ snapshot: SpaceDuplicateSnapshot?) -> some View {
        let progress = snapshot?.progress
        let fraction = progressFraction(progress)
        return VStack(alignment: .leading, spacing: Theme.spacing16) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.spacing16) {
                VStack(alignment: .leading, spacing: Theme.spacing6) {
                    Text(space.duplicateStageTitle)
                        .font(Theme.fontTitle)
                        .foregroundStyle(Theme.textPrimary)
                    Text("只比较内容，不修改文件；遇到云端占位或符号链接会跳过。")
                        .font(Theme.fontCaption)
                        .foregroundStyle(Theme.textSecondary)
                }
                Spacer(minLength: Theme.spacing16)
                Button("停止", action: { Task { await space.cancelDuplicates() } })
                    .buttonStyle(SecondaryButtonStyle())
            }

            ScanFluidHorizonView(startedAt: space.scanStartedAt ?? Date())

            VStack(alignment: .leading, spacing: Theme.spacing6) {
                ProgressView(value: fraction)
                    .progressViewStyle(.linear)
                    .tint(Theme.accent)
                Text(progressCaption(progress, fraction: fraction))
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                    .monospacedDigit()
            }

            HStack(spacing: Theme.spacing12) {
                metric("候选", DisplayFormat.groupedCount(progress?.candidatesCount ?? 0))
                metric("已校验", DisplayFormat.groupedCount(progress?.hashedFiles ?? 0))
                metric("已读取", DisplayFormat.byteCount(progress?.bytesHashed ?? 0))
                metric("耗时", DisplayFormat.seconds(milliseconds: progress?.elapsedMs ?? 0))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, Theme.spacing8)
    }

    private func progressCaption(_ progress: SpaceDuplicateProgress?, fraction: Double) -> String {
        guard let progress, progress.totalToHash > 0 else {
            return "正在按体积分组，准备校验内容…"
        }
        let pct = DisplayFormat.percent(fraction * 100)
        return "已校验 \(DisplayFormat.groupedCount(progress.hashedFiles))"
            + " / \(DisplayFormat.groupedCount(progress.totalToHash)) 个候选 · \(pct)"
    }

    private func progressFraction(_ progress: SpaceDuplicateProgress?) -> Double {
        guard let progress, progress.totalToHash > 0 else { return 0 }
        return min(1, Double(progress.hashedFiles) / Double(progress.totalToHash))
    }

    private func metric(_ title: String, _ value: String) -> some View {
        OverviewBentoCard(padding: Theme.spacing12) {
            VStack(alignment: .leading, spacing: Theme.spacing2) {
                Text(title)
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                Text(value)
                    .font(Theme.fontTitle)
                    .foregroundStyle(Theme.textPrimary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .frame(maxWidth: .infinity, minHeight: Theme.spaceMetricCardMinHeight, alignment: .leading)
        }
    }

    private func resultContent(_ page: SpaceDuplicatePage) -> some View {
        VStack(alignment: .leading, spacing: Theme.spacing12) {
            HStack(spacing: Theme.spacing8) {
                Text(
                    "发现 \(DisplayFormat.groupedCount(UInt64(page.totalGroups))) 组重复文件"
                        + " · 保留每组 1 份最多可释放 \(DisplayFormat.byteCount(page.totalReclaimableBytes))"
                )
                .font(Theme.fontBodyMedium)
                .foregroundStyle(Theme.textPrimary)
                Spacer()
                Text("零默认勾选")
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
            }

            LazyVStack(spacing: Theme.spacing12) {
                ForEach(page.groups) { group in
                    SpaceDuplicateGroupCard(
                        space: space,
                        group: group,
                        onExclude: onExclude
                    )
                }
            }
        }
    }

    private var emptyContent: some View {
        messageCard(
            title: "没有发现重复文件",
            detail: space.canRelaxThreshold
                ? "当前门槛下没有内容完全相同的文件，可以放宽门槛再看看。"
                : "当前目录里没有内容完全相同的文件。",
            primary: space.canRelaxThreshold ? "放宽门槛" : "重新查找",
            action: {
                Task {
                    if space.canRelaxThreshold {
                        await space.relaxThreshold()
                    } else {
                        await space.recheckDuplicates()
                    }
                }
            }
        )
    }

    private func messageCard(
        title: String,
        detail: String,
        primary: String,
        action: @escaping () -> Void
    ) -> some View {
        VStack(spacing: Theme.spacing12) {
            Image(systemName: "square.on.square")
                .font(Theme.fontMessageIcon)
                .foregroundStyle(Theme.textTertiary(for: contrast))
            Text(title)
                .font(Theme.fontCardTitle)
                .foregroundStyle(Theme.textPrimary)
            Text(detail)
                .font(Theme.fontBody)
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
            Button(primary, action: action)
                .buttonStyle(PrimaryButtonStyle())
        }
        .frame(maxWidth: .infinity)
        .padding(Theme.spacing32)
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
        .padding(.vertical, Theme.spacing24)
    }
}
