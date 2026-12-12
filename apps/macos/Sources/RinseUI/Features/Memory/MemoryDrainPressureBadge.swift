import RinseContract
import SwiftUI

/// 释放内存顶栏的内存压力微胶囊。
struct MemoryDrainPressureBadge: View {
    let pressure: PressureLevel

    var body: some View {
        Text(title)
            .font(Theme.fontMicro)
            .foregroundStyle(tint)
            .padding(.horizontal, Theme.spacing6)
            .padding(.vertical, Theme.spacing2)
            .background(background, in: Capsule())
            .help(help)
            .accessibilityLabel("内存压力\(title)：\(help)")
    }

    static func title(for pressure: PressureLevel) -> String {
        switch pressure {
        case .normal: "正常"
        case .warning: "偏高"
        case .critical: "紧张"
        case .unknown: "未知"
        }
    }

    private var title: String {
        Self.title(for: pressure)
    }

    private var help: String {
        switch pressure {
        case .normal: "当前内存压力正常，按需回收缓存即可"
        case .warning: "内存压力偏高，建议回收缓存或重置膨胀后台进程"
        case .critical: "内存压力紧张，系统正在频繁压缩或交换内存"
        case .unknown: "当前内存压力未知"
        }
    }

    private var tint: Color {
        switch pressure {
        case .normal: Theme.textSecondary
        case .warning: Theme.caution
        case .critical: Theme.danger
        case .unknown: Theme.textSecondary
        }
    }

    private var background: Color {
        switch pressure {
        case .normal, .unknown: Theme.surfaceRaised
        case .warning, .critical: tint.opacity(Theme.tintFillOpacity)
        }
    }
}
