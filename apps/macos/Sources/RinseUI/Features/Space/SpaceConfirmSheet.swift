import AppKit
import RinseContract
import SwiftUI

/// 暂存清理前的二次确认：清单、语义标签与诚实说明都在一屏说清。
struct SpaceConfirmSheet: View {
    @Bindable var space: SpaceViewModel

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spacing16) {
            headline
            itemList
            honestyNote
            actions
        }
        .padding(Theme.spacing24)
        .frame(width: Theme.spaceConfirmSheetWidth)
        .background(Theme.surface)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("确认移入废纸篓")
    }

    private var headline: some View {
        VStack(alignment: .leading, spacing: Theme.spacing6) {
            Text("将 \(DisplayFormat.groupedCount(UInt64(space.effectiveStagedEntries.count))) 项移入废纸篓？")
                .font(Theme.fontCardTitle)
                .foregroundStyle(Theme.textPrimary)

            Text("预计释放 \(DisplayFormat.byteCount(space.stagedAllocBytes)) · 按顶层目录去重")
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textTertiary(for: contrast))
                .monospacedDigit()
        }
    }

    private var itemList: some View {
        ScrollView {
            LazyVStack(spacing: Theme.spacing8) {
                ForEach(space.effectiveStagedEntries) { entry in
                    itemRow(entry)
                }
            }
        }
        .frame(maxHeight: Theme.spaceConfirmListMaxHeight)
        .scrollIndicators(.automatic)
    }

    private func itemRow(_ entry: SpaceEntry) -> some View {
        HStack(spacing: Theme.spacing12) {
            Image(nsImage: SpaceIconCache.icon(for: entry.path))
                .resizable()
                .scaledToFit()
                .frame(width: Theme.spacing20, height: Theme.spacing20)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: Theme.spacing2) {
                Text(entry.name)
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)

                Text(entry.path)
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: Theme.spacing8)

            VStack(alignment: .trailing, spacing: Theme.spacing2) {
                Text(DisplayFormat.byteCount(entry.allocBytes))
                    .font(Theme.fontTableNumber)
                    .foregroundStyle(Theme.textPrimary)
                    .monospacedDigit()
                Text(entry.kind == .dir ? "目录" : "文件")
                    .font(Theme.fontMicro)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
            }
        }
        .padding(Theme.spacing8)
        .background(Theme.surfaceSubtle)
        .clipShape(RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous))
    }

    private var honestyNote: some View {
        Text("所有项目都会移入系统废纸篓，不会永久删除；完成后可在结果页一键撤销，或打开废纸篓清空。")
            .font(Theme.fontMicro)
            .foregroundStyle(Theme.textTertiary(for: contrast))
            .fixedSize(horizontal: false, vertical: true)
    }

    private var actions: some View {
        HStack(spacing: Theme.spacing12) {
            Spacer(minLength: 0)

            Button("取消") {
                dismiss()
            }
            .buttonStyle(SecondaryButtonStyle())
            .keyboardShortcut(.cancelAction)
            .disabled(space.isApplying)

            Button {
                Task { await space.applyStaged() }
            } label: {
                if space.isApplying {
                    ProgressView()
                        .controlSize(.small)
                        .tint(Theme.onAccent)
                } else {
                    Text("确认移入废纸篓")
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .keyboardShortcut(.defaultAction)
            .disabled(space.isApplying)
        }
    }
}
