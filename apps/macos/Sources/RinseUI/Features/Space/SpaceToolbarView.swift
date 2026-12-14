import RinseContract
import SwiftUI

/// 空间页工具栏：五段视角、排序与按视角变化的门槛。
struct SpaceToolbarView: View {
    @Bindable var space: SpaceViewModel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
        HStack(spacing: Theme.spacing8) {
            modeControl
            Spacer(minLength: Theme.spacing8)
            if thresholdOptions != nil {
                thresholdMenu
            }
            if space.mode == .duplicates {
                Button {
                    Task { await space.recheckDuplicates() }
                } label: {
                    actionLabel("重新查找", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.plain)
                .fixedSize()
                .accessibilityLabel("重新查找重复文件")
            } else {
                sortMenu
            }
        }
    }

    private var modeControl: some View {
        HStack(spacing: 0) {
            ForEach(SpaceViewModel.Mode.allCases, id: \.title) { mode in
                Button {
                    Task { await space.selectMode(mode) }
                } label: {
                    Text(mode.title)
                        .font(Theme.fontCaption)
                        .foregroundStyle(
                            space.mode == mode ? Theme.textPrimary : Theme.textSecondary
                        )
                        .padding(.horizontal, Theme.spacing12)
                        .padding(.vertical, Theme.spacing6)
                        .background {
                            if space.mode == mode {
                                Capsule()
                                    .fill(Theme.surface)
                                    .shadow(
                                        color: Theme.cardShadow,
                                        radius: Theme.segmentedShadowRadius,
                                        x: 0,
                                        y: Theme.segmentedShadowY
                                    )
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(space.mode == mode ? [.isSelected] : [])
            }
        }
        .padding(Theme.segmentedPadding)
        .background(Capsule().fill(Theme.segmentedTrack))
        .animation(
            reduceMotion ? nil : .easeOut(duration: Theme.transitionDuration),
            value: space.mode
        )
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
                menuLabel(thresholdLabel, systemImage: "line.3.horizontal.decrease")
            }
            .menuStyle(.borderlessButton)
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
            menuLabel(space.sort.title, systemImage: "arrow.up.arrow.down")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .accessibilityLabel("排序方式")
    }

    private func menuLabel(_ title: String, systemImage: String) -> some View {
        HStack(spacing: Theme.spacing4) {
            Image(systemName: systemImage)
                .font(Theme.fontMicro)
            Text(title)
                .font(Theme.fontCaption)
            Image(systemName: "chevron.down")
                .font(Theme.fontMicro)
        }
        .foregroundStyle(Theme.textSecondary)
        .padding(.horizontal, Theme.spacing8)
        .padding(.vertical, Theme.spacing6)
        .background(Theme.surfaceSubtle, in: Capsule())
    }

    private func actionLabel(_ title: String, systemImage: String) -> some View {
        HStack(spacing: Theme.spacing4) {
            Image(systemName: systemImage)
                .font(Theme.fontMicro)
            Text(title)
                .font(Theme.fontCaption)
        }
        .foregroundStyle(Theme.textSecondary)
        .padding(.horizontal, Theme.spacing8)
        .padding(.vertical, Theme.spacing6)
        .background(Theme.surfaceSubtle, in: Capsule())
    }

    private var thresholdOptions: [(value: UInt64, label: String)]? {
        switch space.mode {
        case .largeFiles:
            return Self.largeThresholds
        case .staleFiles:
            return Self.staleThresholds.map { (UInt64($0.value), $0.label) }
        case .duplicates:
            return SpaceViewModel.duplicateThresholds
        case .directory, .installersArchives:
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
        case .directory, .installersArchives:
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
        case .directory, .installersArchives:
            break
        }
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
