import RinseContract
import SwiftUI

/// 空间初始入口态：铺满 `Theme.pageMaxWidth` 的开放工作台。
///
/// 上段开放式存储基线（直接落在暖纸背景上），中段 3 张常用目录浮卡，
/// 下段 2 张视角浮卡，末端发丝线安全铭牌。整体不使用居中白卡。
struct SpaceIntroView: View {
    /// 真实磁盘读数；为空时优雅降级。
    let disk: DiskStat?
    /// 点击目录/视角时触发；携带扫描范围与落点视角。
    let onScan: (SpaceScanScope, SpaceViewModel.Mode) -> Void
    /// 「选择其他目录…」。
    let onChoose: () -> Void
    /// 「本地快照」：只读查询当前卷 APFS 快照。
    let onOpenSnapshots: () -> Void

    @Environment(\.colorSchemeContrast) private var contrast
    @State private var itemCounts: [String: Int] = [:]
    @State private var hoveredDirectoryID: String?
    @State private var hoveredPerspectiveID: String?

    private let groups = SpaceQuickDirectoryCatalog.groups()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: Theme.cardGap) {
                storageHero
                directorySection
                perspectiveSection
            }
            Spacer(minLength: Theme.cardGap)
            SpaceSafetyFooter(includeTopPadding: false)
        }
        .task { await loadItemCounts() }
    }

    // MARK: 上段 · 开放式存储主区

    private var storageHero: some View {
        VStack(alignment: .leading, spacing: Theme.spacing8) {
            HStack(alignment: .center, spacing: Theme.spacing16) {
                headline
                Spacer(minLength: Theme.spacing16)
                HStack(spacing: Theme.spacing12) {
                    Button("开始扫描主目录") { onScan(.home, .directory) }
                        .buttonStyle(PrimaryButtonStyle())
                    Button("选择其他目录…", action: onChoose)
                        .buttonStyle(SecondaryButtonStyle())
                }
                .fixedSize()
            }
            VStack(alignment: .leading, spacing: Theme.spacing8) {
                CapacityGauge(disk: disk, isScanning: false, hasReadError: false)
                legendRow
            }
        }
    }

    @ViewBuilder
    private var headline: some View {
        if let disk {
            let parts = DisplayFormat.byteParts(disk.usedBytes)
            HStack(alignment: .firstTextBaseline, spacing: Theme.spacing4) {
                Text(parts.value)
                    .font(Theme.fontHero)
                    .tracking(Theme.trackingHero)
                    .monospacedDigit()
                Text(parts.unit)
                    .font(Theme.fontTitle)
                    .foregroundStyle(Theme.textTertiary(for: contrast))
                Text(usedSuffix(disk))
                    .font(Theme.fontBody)
                    .foregroundStyle(Theme.textSecondary)
                    .monospacedDigit()
                    .padding(.leading, Theme.spacing4)
            }
        } else {
            Text("看清磁盘，再决定删什么")
                .font(Theme.fontHero)
                .tracking(Theme.trackingHero)
        }
    }

    private func usedSuffix(_ disk: DiskStat) -> String {
        let total = DisplayFormat.byteCount(disk.totalBytes)
        let usedPct =
            disk.totalBytes > 0
            ? Double(disk.usedBytes) / Double(disk.totalBytes) * 100
            : 0
        let pct = DisplayFormat.percent(usedPct)
        return "/ \(total) 已用（\(pct)）"
    }

    private var legendRow: some View {
        HStack(spacing: Theme.spacing16) {
            legend(color: Theme.accent, title: "已用", value: disk.map { DisplayFormat.byteCount($0.usedBytes) })
            legend(
                color: Theme.tick,
                title: "真可写",
                value: disk.map { DisplayFormat.byteCount($0.availableBytes) },
                hasBorder: true
            )
            legend(
                color: Theme.purgeableTint,
                title: "可清除",
                value: disk.map { DisplayFormat.byteCount($0.purgeableBytes) }
            )
        }
    }

    private func legend(
        color: Color,
        title: String,
        value: String?,
        hasBorder: Bool = false
    ) -> some View {
        HStack(spacing: Theme.spacing4) {
            Circle()
                .fill(color)
                .overlay {
                    if hasBorder {
                        Circle()
                            .strokeBorder(
                                Theme.textTertiary(for: contrast),
                                lineWidth: Theme.hairlineWidth
                            )
                    }
                }
                .frame(width: Theme.spaceLegendDot, height: Theme.spaceLegendDot)
            Text(value.map { "\(title) \($0)" } ?? title)
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textSecondary)
                .monospacedDigit()
        }
    }

    // MARK: 中段 · 3 张常用目录浮卡

    private var directorySection: some View {
        HStack(alignment: .top, spacing: Theme.cardGap) {
            ForEach(groups) { group in
                SpaceIntroDirectoryCard(
                    group: group,
                    itemCounts: itemCounts,
                    hoveredDirectoryID: hoveredDirectoryID,
                    onHoverChanged: { id, hovering in
                        if hovering {
                            hoveredDirectoryID = id
                        } else if hoveredDirectoryID == id {
                            hoveredDirectoryID = nil
                        }
                    },
                    onSelect: { directory in onScan(directory.scope, .directory) }
                )
                .frame(maxWidth: .infinity)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .onReliableHover { inside in
            if !inside { hoveredDirectoryID = nil }
        }
    }

    // MARK: 下段 · 2 张视角浮卡

    private var perspectiveSection: some View {
        HStack(alignment: .top, spacing: Theme.cardGap) {
            ForEach(perspectiveSections) { section in
                SpaceIntroPerspectiveCard(
                    title: section.title,
                    items: section.items,
                    hoveredItemID: hoveredPerspectiveID,
                    onHoverChanged: { id, hovering in
                        if hovering {
                            hoveredPerspectiveID = id
                        } else if hoveredPerspectiveID == id {
                            hoveredPerspectiveID = nil
                        }
                    },
                    onSelect: handlePerspective
                )
                .frame(maxWidth: .infinity)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .onReliableHover { inside in
            if !inside { hoveredPerspectiveID = nil }
        }
    }

    private func handlePerspective(_ item: SpacePerspectiveItem) {
        switch item.target {
        case .scan(let mode):
            onScan(.home, mode)
        case .snapshots:
            onOpenSnapshots()
        }
    }

    private var perspectiveSections: [PerspectiveSection] {
        [
            PerspectiveSection(
                id: "volume",
                title: "体量、时间与系统",
                items: [
                    SpacePerspectiveItem(
                        id: "largeFiles", title: "大文件", detail: "≥ 100 MB",
                        symbol: "scalemass", target: .scan(.largeFiles)
                    ),
                    SpacePerspectiveItem(
                        id: "staleFiles", title: "久未变动", detail: "≥ 180 天",
                        symbol: "clock", target: .scan(.staleFiles)
                    ),
                    SpacePerspectiveItem(
                        id: "duplicates", title: "重复文件", detail: "内容哈希",
                        symbol: "doc.on.doc", target: .scan(.duplicates)
                    ),
                    SpacePerspectiveItem(
                        id: "snapshots", title: "本地快照", detail: "APFS 快照",
                        symbol: "clock.arrow.circlepath", target: .snapshots
                    ),
                ]
            ),
            PerspectiveSection(
                id: "category",
                title: "按文件类目",
                items: [
                    SpacePerspectiveItem(
                        id: "installers", title: "安装包与归档", detail: ".dmg / .pkg / .zip",
                        symbol: "archivebox", target: .scan(.installersArchives)
                    ),
                    SpacePerspectiveItem(
                        id: "buildArtifacts", title: "构建产物", detail: "node_modules / target",
                        symbol: "shippingbox", target: .scan(.buildArtifacts)
                    ),
                    SpacePerspectiveItem(
                        id: "mediaProjects", title: "媒体与工程", detail: "视频 / 音频 / 工程",
                        symbol: "waveform", target: .scan(.mediaProjects)
                    ),
                    SpacePerspectiveItem(
                        id: "modelImages", title: "模型与镜像", detail: ".gguf / .iso / 镜像",
                        symbol: "cpu", target: .scan(.modelImages)
                    ),
                ]
            ),
        ]
    }

    // MARK: 顶层项数并发读取

    private func loadItemCounts() async {
        let paths = groups.flatMap { $0.directories.map(\.path) }
        let counts = await withTaskGroup(of: (String, Int?).self) { group in
            for path in paths {
                group.addTask(priority: .utility) {
                    (path, SpaceDirectoryItemCounter.count(atPath: path))
                }
            }
            var result: [String: Int] = [:]
            for await (path, count) in group {
                if let count {
                    result[path] = count
                }
            }
            return result
        }
        itemCounts = counts
    }
}

/// 一张视角分组（标题 + 4 行视角）。
private struct PerspectiveSection: Identifiable {
    let id: String
    let title: String
    let items: [SpacePerspectiveItem]
}
