import Foundation

// ABI 4 的卸载只读契约：已安装应用、单应用卸载计划、孤立残留。
// 字段含义以 `rinse-core::uninstall_model` 为准；未知枚举值一律落回 `unknown`。

/// 应用来源。
package enum AppSource: Decodable, Equatable, Sendable {
    /// 普通拖入或官网下载。
    case direct
    /// Mac App Store。
    case appStore
    /// Homebrew Cask；携带 cask 名。
    case homebrewCask(caskName: String)
    /// 本 App 不认识的来源。
    case unknown

    private struct Homebrew: Decodable {
        /// cask 名。
        let caskName: String

        private enum CodingKeys: String, CodingKey {
            case caskName
        }
    }

    private enum CodingKeys: String, CodingKey {
        case homebrewCask
    }

    /// 解码字符串来源或 `{ "homebrew_cask": { "cask_name": ... } }`。
    package init(from decoder: any Decoder) throws {
        if let raw = try? decoder.singleValueContainer().decode(String.self) {
            switch raw {
            case "direct": self = .direct
            case "app_store": self = .appStore
            default: self = .unknown
            }
            return
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let nested = try? container.decode(Homebrew.self, forKey: .homebrewCask) {
            self = .homebrewCask(caskName: nested.caskName)
        } else {
            self = .unknown
        }
    }
}

/// 匹配置信度。
package enum MatchConfidence: String, LenientDecodable {
    /// 强关联：Bundle ID、App Group、安装回执等直接证据。
    case exact
    /// 弱关联：名称、厂商目录等启发式证据。
    case heuristic
    /// 本 App 不认识的取值。
    case unknown
}

/// 卸载关联项的类别。
package enum UninstallCategory: String, LenientDecodable, Hashable {
    /// 应用本体。
    case appBundle = "app_bundle"
    /// 用户 Application Support。
    case applicationSupport = "application_support"
    /// 用户缓存。
    case caches
    /// 用户偏好。
    case preferences
    /// ByHost 偏好。
    case preferencesByHost = "preferences_by_host"
    /// 用户容器。
    case containers
    /// App Group 容器。
    case groupContainers = "group_containers"
    /// 保存的应用状态。
    case savedState = "saved_state"
    /// 日志。
    case logs
    /// 用户 LaunchAgent。
    case launchAgent = "launch_agent"
    /// HTTP 存储。
    case httpStorages = "http_storages"
    /// WebKit 数据。
    case webKit = "webkit"
    /// Application Scripts。
    case applicationScripts = "application_scripts"
    /// Cookies。
    case cookies
    /// SyncedPreferences。
    case syncedPreferences = "synced_preferences"
    /// PreferencePanes。
    case preferencePanes = "preference_panes"
    /// Services。
    case services
    /// QuickLook 插件。
    case quickLook = "quick_look"
    /// `$HOME` 下隐藏配置。
    case unixDotConfig = "unix_dot_config"
    /// `/private/var/folders` 临时缓存。
    case varTempCache = "var_temp_cache"
    /// 系统 Application Support。
    case systemApplicationSupport = "system_application_support"
    /// 系统缓存。
    case systemCaches = "system_caches"
    /// 系统偏好。
    case systemPreferences = "system_preferences"
    /// 系统 LaunchAgent。
    case systemLaunchAgent = "system_launch_agent"
    /// 系统 LaunchDaemon。
    case systemLaunchDaemon = "system_launch_daemon"
    /// PrivilegedHelperTools。
    case privilegedHelperTools = "privileged_helper_tools"
    /// 系统日志。
    case systemLogs = "system_logs"
    /// 系统 PreferencePanes。
    case systemPreferencePanes = "system_preference_panes"
    /// 系统扩展。
    case systemExtensions = "system_extensions"
    /// `/Users/Shared`。
    case usersShared = "users_shared"
    /// `.pkg` 安装回执。
    case pkgReceipts = "pkg_receipts"
    /// 本 App 不认识的类别。
    case unknown

    /// 是否属于系统域（需要管理员权限）。
    package var isSystem: Bool {
        switch self {
        case .systemApplicationSupport, .systemCaches, .systemPreferences, .systemLaunchAgent,
            .systemLaunchDaemon, .privilegedHelperTools, .systemLogs, .systemPreferencePanes,
            .systemExtensions, .usersShared, .pkgReceipts:
            return true
        default:
            return false
        }
    }
}

/// 已安装应用。
package struct InstalledApp: Decodable, Equatable, Identifiable, Sendable {
    /// 显示名。
    package let name: String
    /// 主 Bundle ID。
    package let bundleID: String
    /// 版本。
    package let version: String
    /// `.app` 绝对路径。
    package let path: String
    /// 包体积。
    package let bundleBytes: UInt64
    /// 来源。
    package let source: AppSource
    /// 最近使用时间（Unix 秒）。
    package let lastUsedUnix: UInt64?
    /// 是否有官方卸载器。
    package let hasOfficialUninstaller: Bool
    /// 是否有系统扩展。
    package let hasSystemExtension: Bool

    /// 列表身份：Bundle ID 与路径组合足够稳定。
    package var id: String { "\(bundleID)@\(path)" }

    private enum CodingKeys: String, CodingKey {
        case name
        case bundleID = "bundleId"
        case version
        case path
        case bundleBytes
        case source
        case lastUsedUnix
        case hasOfficialUninstaller
        case hasSystemExtension
    }
}

/// 运行中的进程。
package struct RunningAppProcess: Decodable, Equatable, Identifiable, Sendable {
    /// 进程 id。
    package let pid: UInt32
    /// 进程名。
    package let name: String
    /// 所属应用 Bundle ID；独立守护进程可能为空。
    package let bundleID: String?
    /// 可执行文件路径。
    package let executablePath: String?

    /// 列表身份。
    package var id: UInt32 { pid }

    private enum CodingKeys: String, CodingKey {
        case pid
        case name
        case bundleID = "bundleId"
        case executablePath
    }
}

/// 一条卸载关联项。
package struct UninstallItem: Decodable, Equatable, Identifiable, Sendable {
    /// 稳定条目 id。
    package let id: String
    /// 绝对路径。
    package let path: String
    /// 类别。
    package let category: UninstallCategory
    /// 字节数。
    package let bytes: UInt64
    /// 匹配置信度。
    package let confidence: MatchConfidence
    /// 匹配依据。
    package let matchReason: String
    /// 是否需要管理员权限。
    package let requiresAdmin: Bool
    /// 是否默认勾选。
    package let defaultChecked: Bool
}

/// 单应用彻底卸载计划。
package struct UninstallPlanReport: Decodable, Equatable, Sendable {
    /// 目标应用。
    package let app: InstalledApp
    /// 关联项。
    package let items: [UninstallItem]
    /// 运行中的相关进程。
    package let runningProcesses: [RunningAppProcess]
    /// 命中的 pkg 回执 id。
    package let pkgReceiptIDs: [String]
    /// 需要向用户说明的事项。
    package let notes: [String]

    private enum CodingKeys: String, CodingKey {
        case app, items, runningProcesses, notes
        case pkgReceiptIDs = "pkgReceiptIds"
    }

    /// 强关联且默认勾选项。
    package var defaultCheckedItems: [UninstallItem] {
        items.filter(\.defaultChecked)
    }

    /// 需要提权的项。
    package var privilegedItems: [UninstallItem] {
        items.filter(\.requiresAdmin)
    }
}

/// 一组孤立残留。
package struct OrphanGroup: Decodable, Equatable, Identifiable, Sendable {
    /// 稳定组 id。
    package let id: String
    /// 推断出的 Bundle ID。
    package let inferredBundleID: String?
    /// 推断出的名称。
    package let inferredName: String
    /// 组内条目。
    package let items: [UninstallItem]
    /// 组总字节数。
    package let totalBytes: UInt64
    /// 最近修改距今天数。
    package let ageDays: UInt64?

    private enum CodingKeys: String, CodingKey {
        case id, inferredName, items, totalBytes, ageDays
        case inferredBundleID = "inferredBundleId"
    }
}

/// 孤立残留扫描结果。
package struct OrphanScanReport: Decodable, Equatable, Sendable {
    /// 扫描时间（Unix 秒）。
    package let scannedAtUnix: UInt64
    /// 分组结果。
    package let groups: [OrphanGroup]
    /// 需要向用户说明的事项。
    package let notes: [String]
}
