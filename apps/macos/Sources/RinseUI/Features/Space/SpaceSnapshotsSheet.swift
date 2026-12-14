import RinseContract
import SwiftUI

/// APFS 本地快照只读弹窗：归属、可清除性与参考命令，不提供删除入口。
struct SpaceSnapshotsSheet: View {
    @Bindable var space: SpaceViewModel

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dismiss) private var dismiss
    @State private var copiedUUID: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spacing16) {
            header
            honestyNote
            content
        }
        .padding(Theme.spacing24)
        .frame(width: Theme.spaceSnapshotSheetWidth, height: Theme.spaceSnapshotSheetHeight)
        .background(Theme.surface)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("APFS 本地快照")
    }

    private var header: some View {
        HStack(alignment: .top, spacing: Theme.spacing12) {
            VStack(alignment: .leading, spacing: Theme.spacing4) {
                Text("APFS 本地快照")
                    .font(Theme.fontCardTitle)
                    .foregroundStyle(Theme.textPrimary)
                Text(space.snapshotReport?.mountPoint ?? "正在读取当前卷…")
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: Theme.spacing8)

            Button("刷新") {
                Task { await space.refreshSnapshots() }
            }
            .buttonStyle(SecondaryButtonStyle())
            .disabled(space.isLoadingSnapshots)

            Button("关闭") {
                dismiss()
            }
            .buttonStyle(SecondaryButtonStyle())
            .keyboardShortcut(.cancelAction)
        }
    }

    private var honestyNote: some View {
        HStack(alignment: .top, spacing: Theme.spacing8) {
            Image(systemName: "info.circle")
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.accent)
            Text(
                "本地快照由 macOS 或时间机器创建，常计入 APFS 可清除空间。"
                    + "因删除快照不可移入废纸篓且不可撤销，Rinse 仅提供只读查看。"
            )
            .font(Theme.fontMicro)
            .foregroundStyle(Theme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(Theme.spacing12)
        .background(Theme.accentSubtle, in: RoundedRectangle(cornerRadius: Theme.radiusChip))
    }

    @ViewBuilder private var content: some View {
        if space.isLoadingSnapshots, space.snapshotReport == nil {
            ProgressView("正在读取本地快照…")
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textSecondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let report = space.snapshotReport, report.apfsSupported, !report.snapshots.isEmpty {
            snapshotList(report.snapshots)
        } else {
            emptyState
        }
    }

    private func snapshotList(_ snapshots: [SpaceApfsSnapshot]) -> some View {
        ScrollView(.vertical) {
            LazyVStack(spacing: Theme.spacing8) {
                ForEach(snapshots, id: \.uuid) { snapshot in
                    snapshotRow(snapshot)
                }
            }
        }
        .scrollIndicators(.automatic)
    }

    private func snapshotRow(_ snapshot: SpaceApfsSnapshot) -> some View {
        HStack(alignment: .center, spacing: Theme.spacing12) {
            VStack(alignment: .leading, spacing: Theme.spacing6) {
                Text(snapshot.name)
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                HStack(spacing: Theme.spacing6) {
                    badge(snapshot.kindLabel, foreground: Theme.textSecondary, background: Theme.surfaceRaised)
                    if snapshot.purgeable {
                        badge(
                            "可清除", foreground: Theme.caution, background: Theme.caution.opacity(Theme.tintFillOpacity))
                    }
                    Text(timestampLine(snapshot))
                        .font(Theme.fontMicro)
                        .foregroundStyle(Theme.textTertiary(for: contrast))
                        .monospacedDigit()
                }
            }

            Spacer(minLength: Theme.spacing8)

            if let command = snapshot.referenceCommand {
                Button(copiedUUID == snapshot.uuid ? "已复制" : "复制终端命令") {
                    space.copySnapshotCommand(command)
                    copiedUUID = snapshot.uuid
                    Task {
                        try? await Task.sleep(nanoseconds: Theme.spaceCopiedFeedbackNanoseconds)
                        if copiedUUID == snapshot.uuid {
                            copiedUUID = nil
                        }
                    }
                }
                .buttonStyle(.plain)
                .font(Theme.fontMicro)
                .foregroundStyle(Theme.accent)
            }
        }
        .padding(Theme.spacing12)
        .frame(minHeight: Theme.spaceSnapshotRowMinHeight)
        .background(Theme.surfaceSubtle, in: RoundedRectangle(cornerRadius: Theme.radiusChip))
    }

    private func badge(_ title: String, foreground: Color, background: Color) -> some View {
        Text(title)
            .font(Theme.fontMicro)
            .foregroundStyle(foreground)
            .padding(.horizontal, Theme.spacing6)
            .padding(.vertical, Theme.spacing2)
            .background(background, in: Capsule())
    }

    private func timestampLine(_ snapshot: SpaceApfsSnapshot) -> String {
        guard let created = snapshot.createdUnix else { return "XID \(snapshot.xid)" }
        let date = Date(timeIntervalSince1970: TimeInterval(created))
        return date.formatted(date: .abbreviated, time: .shortened)
    }

    private var emptyState: some View {
        VStack(spacing: Theme.spacing12) {
            Image(systemName: "externaldrive")
                .font(Theme.fontScanHero)
                .foregroundStyle(Theme.textTertiary(for: contrast))
            Text(space.snapshotReport?.note ?? "当前卷没有本地快照。")
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(Theme.spacing24)
        .background(Theme.surfaceSubtle, in: RoundedRectangle(cornerRadius: Theme.radiusSurface))
    }
}
