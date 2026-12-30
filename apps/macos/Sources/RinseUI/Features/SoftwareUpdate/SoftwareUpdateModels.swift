import Foundation
import RinseContract

/// 候选更新的来源；仅覆盖支持自动检查的渠道。
package enum SoftwareUpdateSource: Equatable, Sendable {
    /// Homebrew Cask；携带本地已识别的 cask 名。
    case homebrewCask(String)
    /// 可从 Appcast 检查的 Sparkle 应用。
    case sparkle

    /// 展示用来源短标签。
    package var label: String {
        switch self {
        case .homebrewCask: "Homebrew"
        case .sparkle: "Sparkle"
        }
    }

    /// 可排队升级的 Homebrew Cask。
    package var isHomebrew: Bool {
        if case .homebrewCask = self { return true }
        return false
    }
}

/// 最近一次检查所处的阶段。
package enum SoftwareUpdateCheckPhase: Equatable, Sendable {
    /// 尚未检查。
    case idle
    /// 正在检查。
    case checking
    /// 检查完成；是否发现新版本由 `items` 决定。
    case done
    /// 检查失败。
    case failed(String)
}

/// 单个更新条目的执行阶段。
package enum SoftwareUpdateActionState: Equatable, Sendable {
    /// 没有正在进行的动作。
    case idle
    /// 等待串行升级。
    case queued
    /// 正在升级。
    case updating
    /// 已升级。
    case updated
    /// 升级失败；需密码的 Cask 另带手动执行命令。
    case failed(message: String, manualCommand: String? = nil)
}

/// 一条候选更新；不含不支持自动检查的直装项。
package struct SoftwareUpdateItem: Equatable, Identifiable, Sendable {
    /// 目标已安装应用。
    package let app: InstalledApp
    /// 发现的新版本号。
    package let targetVersion: String
    /// 更新日志摘要。
    package let releaseNotesSummary: String?
    /// 更新日志链接。
    package let releaseNotesURL: URL?
    /// 新版本的下载链接。
    package let downloadURL: URL?
    /// 更新来源。
    package let source: SoftwareUpdateSource
    /// 执行状态。
    package var actionState: SoftwareUpdateActionState = .idle

    /// 与已安装应用的行身份保持一致。
    package var id: String { app.id }
    /// 本地已安装版本，直接取自 `app`。
    package var currentVersion: String { app.version }
}

/// 第三方软件更新的本地偏好。
package struct SoftwareUpdatePrefs: Codable, Equatable, Sendable {
    /// `bundleID -> targetVersion`。
    package var skippedVersions: [String: String]

    /// 默认不跳过任何版本。
    package init(skippedVersions: [String: String] = [:]) {
        self.skippedVersions = skippedVersions
    }

    /// 默认偏好文件：`~/Library/Application Support/Rinse/software-update-prefs.json`。
    package static var defaultURL: URL? {
        AppSupportStore.fileURL(named: "software-update-prefs.json")
    }

    /// 从文件读取偏好；文件缺失或损坏时静默返回默认值。
    package static func load(from url: URL) -> SoftwareUpdatePrefs {
        guard let data = try? Data(contentsOf: url),
            let prefs = try? JSONDecoder().decode(SoftwareUpdatePrefs.self, from: data)
        else { return SoftwareUpdatePrefs() }
        return prefs
    }

    /// 自动创建父目录并原子写入偏好；写盘失败静默忽略，不影响内存态。
    package func save(to url: URL) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        try? AppSupportStore.writeAtomic(data, to: url)
    }
}
