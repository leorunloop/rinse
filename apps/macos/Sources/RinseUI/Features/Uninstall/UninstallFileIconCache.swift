import AppKit

/// 卸载列表的文件图标缓存；委托给全局 `FileIconCache` 复用同一带上限缓存。
@MainActor
enum UninstallFileIconCache {
    static func icon(for path: String) -> NSImage {
        FileIconCache.icon(for: path)
    }
}
