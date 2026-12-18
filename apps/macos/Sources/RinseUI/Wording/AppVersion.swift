import Foundation

/// 应用版本号单一事实源：统一读取 `Info.plist`，避免界面硬编码与发版号脱节。
package enum AppVersion {
    /// GitHub Releases 发布页地址（当前分发路线）。
    package static let releasesURL = URL(string: "https://github.com/leorunloop/rinse/releases")

    /// 当前版本短号（如 `0.1.13`），未打包开发态回退为 `dev`。
    package static var current: String {
        displayVersion(from: Bundle.main.infoDictionary)
    }

    /// 概览页底部铭牌展示文案（如 `Rinse 0.1.13`）。
    package static var footerCaption: String {
        "Rinse \(current)"
    }

    /// 设置窗「关于」分区展示文案（如 `0.1.13` 或 `0.1.13 (42)`，开发态为 `开发版`）。
    package static var settingsDisplayText: String {
        settingsLabel(from: Bundle.main.infoDictionary)
    }

    package static func displayVersion(from info: [String: Any]?) -> String {
        guard let short = normalizedString(info?["CFBundleShortVersionString"]) else {
            return "dev"
        }
        return short
    }

    package static func settingsLabel(from info: [String: Any]?) -> String {
        guard let short = normalizedString(info?["CFBundleShortVersionString"]) else {
            return "开发版"
        }
        if let build = normalizedString(info?["CFBundleVersion"]), build != short {
            return "\(short) (\(build))"
        }
        return short
    }

    private static func normalizedString(_ raw: Any?) -> String? {
        guard let value = raw as? String else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
