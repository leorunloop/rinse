import RinseContract
import SwiftUI

/// 右侧读数面板：CPU、磁盘可用、内存已用、Swap 各一行，每秒刷新；读不到时在最下面写明原因。
struct ReadoutsPanel: View {
    /// 没有数值可显示时的占位。
    private static let valuePlaceholder = DisplayFormat.unavailable

    /// Swap 行 ⓘ 的全文；鼠标悬停提示用同一段话的短版。
    private static let swapExplanation = """
        Swap（交换内存）是磁盘上的备用内存：物理内存不够时，系统把不常用的内存页换到这里。\
        macOS 的 swap 总量会按需增长，所以这里报字节而不报百分比。\
        占用高通常说明内存吃紧，但清理工具无法直接「清 swap」。
        """
    private static let swapHint = "Swap 是磁盘上的备用内存，物理内存不够时启用；总量按需增长，清理工具无法直接释放。"

    let model: AppModel

    var body: some View {
        PanelSurface {
            VStack(spacing: Theme.spacing12) {
                ReadoutRow(label: "CPU", value: cpuValue, detail: cpuDetail)
                Hairline()
                ReadoutRow(
                    label: "磁盘可用",
                    value: value { DisplayFormat.byteCount($0.disk.importantAvailableBytes) },
                    detail: detail { $0.disk.availabilityCaption }
                )
                Hairline()
                ReadoutRow(
                    label: "内存已用",
                    value: value { DisplayFormat.percent($0.memory.usedPercent) },
                    detail: detail { "压力：\($0.memory.pressure.label)" }
                )
                Hairline()
                ReadoutRow(
                    label: "Swap",
                    value: value { DisplayFormat.byteCount($0.memory.swapUsedBytes) },
                    // 只报字节：swap 总量是动态增长的，拿它做分母的百分比没有可比性。
                    detail: detail { "已分配 \(DisplayFormat.byteCount($0.memory.swapTotalBytes))" },
                    explanation: Self.swapExplanation
                )
                .help(Self.swapHint)
                if let error = model.statusError {
                    Hairline()
                    Text(error)
                        .font(Theme.fontCaption)
                        .foregroundStyle(Theme.danger)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private func value(_ text: (StatusReport) -> String) -> String {
        model.status.map(text) ?? Self.valuePlaceholder
    }

    private func detail(_ text: (StatusReport) -> String) -> String {
        model.status.map(text) ?? detailPlaceholder
    }

    /// 还没读到系统状态时明细行的占位：读取失败了就直说，不停在「读取中」。
    private var detailPlaceholder: String {
        model.statusError == nil ? "读取中" : "读取失败"
    }

    /// 没有样本时显示占位，绝不显示 0%。
    private var cpuValue: String {
        model.cpu.map { DisplayFormat.percent($0.usagePercent) } ?? Self.valuePlaceholder
    }

    private var cpuDetail: String {
        if let cpu = model.cpu {
            return cpu.caption
        }
        return model.status == nil ? detailPlaceholder : "等待采样"
    }
}

/// 一行读数：左侧标签（可带 ⓘ 说明），右侧数值与一行明细。
private struct ReadoutRow: View {
    /// 说明气泡的版面：固定宽度，正文按这个行距排开。
    private static let explanationWidth: CGFloat = 300
    private static let explanationLineSpacing: CGFloat = 3

    let label: String
    let value: String
    let detail: String
    /// 非空时在标签旁显示 ⓘ，点开后显示这段说明。
    var explanation: String?

    @State private var isShowingExplanation = false

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            HStack(spacing: Theme.spacing4) {
                Text(label)
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textSecondary)
                if let explanation {
                    explanationButton(explanation)
                }
            }
            Spacer(minLength: Theme.spacing8)
            VStack(alignment: .trailing, spacing: Theme.spacing2) {
                Text(value)
                    .font(Theme.fontReadout)
                    .foregroundStyle(Theme.textPrimary)
                Text(detail)
                    .font(Theme.fontCaption)
                    .foregroundStyle(Theme.textTertiary)
            }
        }
    }

    private func explanationButton(_ explanation: String) -> some View {
        Button {
            isShowingExplanation.toggle()
        } label: {
            Image(systemName: "info.circle")
                .font(Theme.fontInlineIcon)
                .foregroundStyle(Theme.textTertiary)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(label) 说明")
        .popover(isPresented: $isShowingExplanation) {
            Text(explanation)
                .font(Theme.fontCaption)
                .foregroundStyle(Theme.textPrimary)
                .lineSpacing(Self.explanationLineSpacing)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: Self.explanationWidth, alignment: .leading)
                .padding(Theme.spacing16)
        }
    }
}
