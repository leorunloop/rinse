import CoreGraphics

/// 分段比例条的通用几何布局算法：给小占比段兜底最小可见宽度，再按其余段的可用余量等比例扣回，确保整条严丝合缝不溢出。
enum SegmentedBarLayout {
    struct SegmentRect: Equatable {
        let index: Int
        let minX: CGFloat
        let width: CGFloat
    }

    static func segments(
        shares: [Double],
        totalWidth: CGFloat,
        minWidth: CGFloat,
        gap: CGFloat
    ) -> [SegmentRect] {
        guard totalWidth > 0, !shares.isEmpty else { return [] }
        let totalGap = CGFloat(max(0, shares.count - 1)) * gap
        let usableWidth = max(0, totalWidth - totalGap)
        guard usableWidth > 0 else { return [] }

        var widths = shares.map { usableWidth * CGFloat(max(0, $0)) }
        var deficit: CGFloat = 0
        for idx in widths.indices where widths[idx] < minWidth {
            deficit += minWidth - widths[idx]
            widths[idx] = minWidth
        }

        if deficit > 0 {
            let slack = widths.map { max(0, $0 - minWidth) }
            let totalSlack = slack.reduce(0, +)
            if totalSlack > 0 {
                let absorb = min(deficit, totalSlack)
                for idx in widths.indices where slack[idx] > 0 {
                    widths[idx] -= absorb * (slack[idx] / totalSlack)
                }
            }
        }

        var result: [SegmentRect] = []
        result.reserveCapacity(widths.count)
        var cursor: CGFloat = 0
        for (idx, width) in widths.enumerated() {
            result.append(SegmentRect(index: idx, minX: cursor, width: width))
            cursor += width + gap
        }
        return result
    }
}
