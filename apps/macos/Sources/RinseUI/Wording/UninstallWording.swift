import Foundation
import RinseContract

extension UninstallCategory {
    /// 卸载关联项的中文分类名。
    var uninstallLabel: String {
        switch self {
        case .appBundle: "应用本体"
        case .applicationSupport: "支持数据"
        case .caches: "缓存"
        case .preferences: "偏好设置"
        case .preferencesByHost: "偏好设置（按主机）"
        case .containers: "容器"
        case .groupContainers: "共享容器"
        case .savedState: "保存状态"
        case .logs: "日志"
        case .launchAgent: "用户启动项"
        case .httpStorages: "网页存储"
        case .webKit: "WebKit 数据"
        case .applicationScripts: "应用脚本"
        case .cookies: "Cookies"
        case .syncedPreferences: "同步偏好"
        case .preferencePanes: "偏好面板"
        case .services: "服务"
        case .quickLook: "快速预览"
        case .unixDotConfig: "隐藏配置"
        case .varTempCache: "临时缓存"
        case .systemApplicationSupport: "系统支持数据"
        case .systemCaches: "系统缓存"
        case .systemPreferences: "系统偏好"
        case .systemLaunchAgent: "系统启动代理"
        case .systemLaunchDaemon: "系统启动守护"
        case .privilegedHelperTools: "特权 Helper"
        case .systemLogs: "系统日志"
        case .systemPreferencePanes: "系统偏好面板"
        case .systemExtensions: "系统扩展"
        case .usersShared: "共享目录"
        case .pkgReceipts: "安装回执"
        case .unknown: "其他"
        }
    }

    /// 关联项行首的类别图标。
    var uninstallSystemImage: String {
        switch self {
        case .appBundle: "app"
        case .applicationSupport: "folder"
        case .caches: "archivebox"
        case .preferences: "slider.horizontal.3"
        case .preferencesByHost: "slider.horizontal.3"
        case .containers: "cube"
        case .groupContainers: "square.stack.3d.up"
        case .savedState: "clock.arrow.circlepath"
        case .logs: "doc.text"
        case .launchAgent: "bolt"
        case .httpStorages: "network"
        case .webKit: "safari"
        case .applicationScripts: "curlybraces"
        case .cookies: "circle.grid.2x2"
        case .syncedPreferences: "arrow.triangle.2.circlepath"
        case .preferencePanes: "gearshape"
        case .services: "wrench.and.screwdriver"
        case .quickLook: "eye"
        case .unixDotConfig: "terminal"
        case .varTempCache: "clock"
        case .systemApplicationSupport: "folder.badge.gearshape"
        case .systemCaches: "archivebox"
        case .systemPreferences: "slider.horizontal.3"
        case .systemLaunchAgent: "bolt.fill"
        case .systemLaunchDaemon: "bolt.horizontal.fill"
        case .privilegedHelperTools: "key"
        case .systemLogs: "doc.text"
        case .systemPreferencePanes: "gearshape"
        case .systemExtensions: "puzzlepiece.extension"
        case .usersShared: "person.2"
        case .pkgReceipts: "shippingbox"
        case .unknown: "questionmark.folder"
        }
    }
}

extension AppSource {
    /// 应用来源的短徽章文案。
    var uninstallBadge: String? {
        switch self {
        case .direct: nil
        case .appStore: "App Store"
        case .homebrewCask: "Homebrew"
        case .unknown: nil
        }
    }
}

/// 卸载页路径写法：与 Finder/PearCleaner 一致的面包屑形式。
enum UninstallPathFormat {
    static func breadcrumb(_ path: String) -> String {
        let components = (path as NSString).pathComponents
            .filter { $0 != "/" && $0 != "private" }
        return components.isEmpty ? path : components.joined(separator: " > ")
    }

    /// 孤立残留条目使用自然斜杠，并把 `$HOME` 缩写成 `~`。
    static func homePath(_ path: String) -> String {
        (path as NSString).abbreviatingWithTildeInPath
    }
}

/// 卸载页专用的字节写法：保留两位小数，避免同一屏内的大小精度参差。
enum UninstallFormat {
    private static let bytesPerKB: UInt64 = 1_000
    private static let bytesPerMB: UInt64 = 1_000_000
    private static let bytesPerGB: UInt64 = 1_000_000_000
    private static let kbRolloverBytes: UInt64 = 999_950
    private static let mbRolloverBytes: UInt64 = 999_950_000

    /// 自适应单位显示两位小数；不足 1 KB 时显示整数字节。
    static func byteCount(_ bytes: UInt64) -> String {
        if bytes < bytesPerKB {
            return "\(bytes) B"
        }
        if bytes < kbRolloverBytes {
            return "\(twoDecimals(Double(bytes) / Double(bytesPerKB))) KB"
        }
        if bytes < mbRolloverBytes {
            return "\(twoDecimals(Double(bytes) / Double(bytesPerMB))) MB"
        }
        return "\(twoDecimals(Double(bytes) / Double(bytesPerGB))) GB"
    }

    private static func twoDecimals(_ value: Double) -> String {
        String(format: "%.2f", value)
    }
}
