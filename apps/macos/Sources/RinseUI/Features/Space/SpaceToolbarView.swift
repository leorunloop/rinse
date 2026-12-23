import RinseContract
import SwiftUI

/// 空间结果页轻量化筛选条：文件类目、视角门槛与排序方式。
///
/// 主视角四段分段栏已收拢至顶栏 `SpaceHeaderBar`，此处只保留安静的筛选与排序控件。
struct SpaceToolbarView: View {
    @Bindable var space: SpaceViewModel
    var onAnalyzeAI: (() -> Void)?

    private static let categoryModes: [SpaceViewModel.Mode] = [
        .installersArchives, .buildArtifacts, .mediaProjects, .modelImages,
    ]
    private static let largeThresholds: [(value: UInt64, label: String)] = [
        (100_000_000, "100 MB"),
        (500_000_000, "500 MB"),
        (1_000_000_000, "1 GB"),
    ]
    private static let staleThresholds: [(value: UInt32, label: String)] = [
        (90, "90 天"),
        (180, "180 天"),
        (365, "1 年"),
    ]

    var body: some View {
        HStack(spacing: Theme.spacing12) {

            if let onAnalyzeAI {
                SpaceAIActionButton(
                    isAnalyzing: space.mode == .duplicates
                        ? space.ai.isAnalyzingDuplicates
                        : space.ai.isAnalyzingBatch,
                    progressLabel: space.mode == .duplicates
                        ? space.ai.duplicateAnalyzingHint
                        : space.ai.analyzingHint,
                    isDisabled: space.mode == .duplicates
                        ? (space.duplicateSnapshot?.page?.groups.isEmpty ?? true)
                        : (space.entries.isEmpty || space.isQuerying),
                    action: onAnalyzeAI
                )
            }
            Spacer(minLength: Theme.spacing8)
            if thresholdOptions != nil {
                thresholdMenu
            }
            if space.mode == .duplicates {
                SpaceToolbarActionPill(title: "重新查找", systemImage: "arrow.clockwise") {
                    Task { await space.recheckDuplicates() }
                }
                .accessibilityLabel("重新查找重复文件")
            } else {
                sortMenu
            }
            categoryMenu
        }
    }

    private var categoryMenu: some View {
        let isCategory = Self.categoryModes.contains(space.mode)
        return Menu {
            ForEach(Self.categoryModes, id: \.title) { mode in
                Button {
                    Task { await space.selectMode(mode) }
                } label: {
                    if space.mode == mode {
                        Label(mode.title, systemImage: "checkmark")
                    } else {
                        Text(mode.title)
                    }
                }
            }
        } label: {
            SpaceToolbarMenuLabel(
                title: isCategory ? space.mode.title : "文件类目",
                isActive: isCategory
            )
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("文件类目视角")
    }

    @ViewBuilder private var thresholdMenu: some View {
        if let options = thresholdOptions {
            Menu {
                ForEach(options, id: \.label) { option in
                    Button(option.label) {
                        Task { await applyThreshold(option.value) }
                    }
                }
            } label: {
                SpaceToolbarMenuLabel(title: thresholdLabel, isActive: false)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("门槛筛选")
        }
    }

    private var sortMenu: some View {
        Menu {
            ForEach(SpaceSortBy.allCases, id: \.title) { sort in
                Button(sort.title) {
                    Task { await space.selectSort(sort) }
                }
            }
        } label: {
            SpaceToolbarMenuLabel(title: space.sort.title, isActive: false)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("排序方式")
    }

    private var thresholdOptions: [(value: UInt64, label: String)]? {
        switch space.mode {
        case .largeFiles:
            return Self.largeThresholds
        case .staleFiles:
            return Self.staleThresholds.map { (UInt64($0.value), $0.label) }
        case .duplicates:
            return SpaceViewModel.duplicateThresholds
        case .directory, .installersArchives, .buildArtifacts, .mediaProjects, .modelImages:
            return nil
        }
    }

    private var thresholdLabel: String {
        switch space.mode {
        case .largeFiles:
            return Self.largeThresholds.first { $0.value == space.largeFileThreshold }?.label ?? "门槛"
        case .staleFiles:
            return Self.staleThresholds.first { $0.value == space.staleDays }?.label ?? "门槛"
        case .duplicates:
            return SpaceViewModel.duplicateThresholds.first {
                $0.value == space.duplicateMinBytes
            }?.label ?? "门槛"
        case .directory, .installersArchives, .buildArtifacts, .mediaProjects, .modelImages:
            return "门槛"
        }
    }

    private func applyThreshold(_ value: UInt64) async {
        switch space.mode {
        case .largeFiles:
            await space.selectLargeFileThreshold(value)
        case .staleFiles:
            await space.selectStaleDays(UInt32(value))
        case .duplicates:
            await space.selectDuplicateMinBytes(value)
        case .directory, .installersArchives, .buildArtifacts, .mediaProjects, .modelImages:
            break
        }
    }
}

private struct SpaceToolbarMenuLabel: View {
    let title: String
    let isActive: Bool

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: Theme.spacing4) {
            Text(title)
                .font(Theme.fontCaption)
            Image(systemName: "chevron.down")
                .font(Theme.fontMicro)
                .foregroundStyle(
                    isActive
                        ? Theme.accent
                        : (isHovered ? Theme.textPrimary : Theme.textTertiary(for: contrast))
                )
        }
        .foregroundStyle(isActive ? Theme.accent : (isHovered ? Theme.textPrimary : Theme.textSecondary))
        .padding(.horizontal, isActive ? Theme.spacing8 : Theme.spacing6)
        .padding(.vertical, Theme.spacing4)
        .background(
            isActive ? Theme.accentSubtle : (isHovered ? Theme.segmentedTrack : Color.clear),
            in: RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous)
        )
        .contentShape(RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous))
        .onReliableHover { isHovered = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration), value: isHovered)
    }
}

private struct SpaceToolbarActionPill: View {
    let title: String
    let systemImage: String
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.spacing4) {
                Image(systemName: systemImage)
                    .font(Theme.fontMicro)
                Text(title)
                    .font(Theme.fontCaption)
            }
            .foregroundStyle(isHovered ? Theme.textPrimary : Theme.textSecondary)
            .padding(.horizontal, Theme.spacing6)
            .padding(.vertical, Theme.spacing4)
            .background(
                isHovered ? Theme.segmentedTrack : Color.clear,
                in: RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous))
        }
        .buttonStyle(PressedOpacityButtonStyle())
        .fixedSize()
        .onReliableHover { isHovered = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration), value: isHovered)
    }
}

extension SpaceSortBy: CaseIterable {
    package static var allCases: [SpaceSortBy] {
        [.allocBytesDesc, .modifiedAsc, .nameAsc]
    }

    var title: String {
        switch self {
        case .allocBytesDesc: "按体积"
        case .modifiedAsc: "按未变动天数"
        case .nameAsc: "按名称"
        default: "按体积"
        }
    }
}
