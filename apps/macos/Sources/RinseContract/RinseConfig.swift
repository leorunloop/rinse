import Foundation

/// 用户级配置，与 Rust `RinseConfig` JSON 一一对应。
package struct RinseConfig: Codable, Equatable, Sendable {
    /// schema 版本；当前为 1。
    package var schemaVersion: Int
    /// 默认清理档位。
    package var defaultPanel: DefaultPanelPreference
    /// 全局排除路径。
    package var excludedPaths: [String]
    /// 完成后播放提示音。
    package var soundEnabled: Bool
    /// 定时只读扫描配置。
    package var schedule: ScheduleConfig

    package init(
        schemaVersion: Int = 1,
        defaultPanel: DefaultPanelPreference = .auto,
        excludedPaths: [String] = [],
        soundEnabled: Bool = true,
        schedule: ScheduleConfig = .init()
    ) {
        self.schemaVersion = schemaVersion
        self.defaultPanel = defaultPanel
        self.excludedPaths = excludedPaths
        self.soundEnabled = soundEnabled
        self.schedule = schedule
    }

    /// 零配置状态下的默认值。
    package static let `default` = RinseConfig()

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case defaultPanel
        case excludedPaths
        case soundEnabled
        case schedule
    }

    package init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        defaultPanel =
            try container.decodeIfPresent(DefaultPanelPreference.self, forKey: .defaultPanel)
            ?? .auto
        excludedPaths =
            try container.decodeIfPresent([String].self, forKey: .excludedPaths) ?? []
        soundEnabled =
            try container.decodeIfPresent(Bool.self, forKey: .soundEnabled) ?? true
        schedule =
            try container.decodeIfPresent(ScheduleConfig.self, forKey: .schedule)
            ?? ScheduleConfig()
    }
}

/// 默认清理档位偏好。
package enum DefaultPanelPreference: String, Codable, CaseIterable, LenientDecodable {
    /// 智能投放。
    case auto
    /// 快洗。
    case quick
    /// 标准洗。
    case standard
    /// 强力洗。
    case heavy
    /// 轻柔洗。
    case delicate
    /// 未来版本新增、当前版本尚不认识的档位。
    case unknown

    /// 设置窗只展示当前版本支持的明确档位。
    package static let selectableCases: [DefaultPanelPreference] = [
        .auto, .quick, .standard, .heavy, .delicate,
    ]

    /// 设置窗展示名。
    package var title: String {
        switch self {
        case .auto: "智能"
        case .quick: "快洗"
        case .standard: "标准"
        case .heavy: "强力"
        case .delicate: "轻柔"
        case .unknown: "未知"
        }
    }
}

/// 定时只读扫描配置。
package struct ScheduleConfig: Codable, Equatable, Sendable {
    /// 是否启用。
    package var enabled: Bool
    /// 间隔小时，24–720。
    package var intervalHours: Int
    /// 扫描使用的档位。
    package var panel: DefaultPanelPreference

    package init(
        enabled: Bool = false,
        intervalHours: Int = 168,
        panel: DefaultPanelPreference = .auto
    ) {
        self.enabled = enabled
        self.intervalHours = intervalHours
        self.panel = panel
    }

    private enum CodingKeys: String, CodingKey {
        case enabled
        case intervalHours
        case panel
    }

    package init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        intervalHours =
            try container.decodeIfPresent(Int.self, forKey: .intervalHours) ?? 168
        panel =
            try container.decodeIfPresent(DefaultPanelPreference.self, forKey: .panel)
            ?? .auto
    }
}

/// 清理后离线复核建议。
package struct ApplyReviewAdvice: Decodable, Equatable, Sendable {
    /// 策略标识。
    package let policy: String
    /// 一行主结论。
    package let headline: String
    /// 最多三条建议。
    package let suggestions: [String]
}
