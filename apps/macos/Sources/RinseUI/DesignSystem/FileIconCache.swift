import AppKit

/// 全站统一的文件与应用图标缓存：使用带上限的 `NSCache`，避免滚动时反复调用 `NSWorkspace` 或无限增长内存。
@MainActor
enum FileIconCache {
    private static let cache: NSCache<NSString, NSImage> = {
        let store = NSCache<NSString, NSImage>()
        store.countLimit = 512
        return store
    }()

    static func icon(for path: String) -> NSImage {
        let key = path as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }
        let image = NSWorkspace.shared.icon(forFile: path)
        cache.setObject(image, forKey: key)
        return image
    }

    static func optionalIcon(for path: String?) -> NSImage? {
        guard let path, !path.isEmpty else { return nil }
        return icon(for: path)
    }
}
