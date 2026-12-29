import AppKit
import CoreGraphics
import SwiftUI

/// 全站统一的文件与应用图标缓存：带上限的 `NSCache` + 后台线程取图与 `CGContext` 预缩放，
/// 确保滚动期间主线程零磁盘 I/O、零 `lockFocus()` 光栅化阻塞。
@MainActor
enum FileIconCache {
    private static let cache: NSCache<NSString, NSImage> = {
        let store = NSCache<NSString, NSImage>()
        store.countLimit = 1_024
        return store
    }()

    /// 同步读取内存缓存，不触发 `NSWorkspace` 磁盘/LaunchServices I/O。
    static func cachedIcon(for path: String) -> NSImage? {
        cache.object(forKey: path as NSString)
    }

    /// 同步获取图标（仅供非列表或必须即时展示的少量视图使用）。
    static func icon(for path: String) -> NSImage {
        let key = path as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }
        let image = makeCachedImage(from: renderDownscaledCGImage(for: path), fallbackPath: path)
        cache.setObject(image, forKey: key)
        return image
    }

    /// 异步获取并预缩放图标：命中缓存直接返回，行滚出视口时自动联动取消后台任务。
    static func loadIcon(for path: String) async -> NSImage? {
        let key = path as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }
        let worker = Task.detached(priority: .utility) { () -> CGImage? in
            Self.renderDownscaledCGImage(for: path)
        }
        let cgImage = await withTaskCancellationHandler {
            await worker.value
        } onCancel: {
            worker.cancel()
        }
        guard !Task.isCancelled else { return nil }
        let image = makeCachedImage(from: cgImage, fallbackPath: path)
        cache.setObject(image, forKey: key)
        return image
    }

    private nonisolated static let iconPixelSize = 64
    private static let iconPointSize: CGFloat = 32

    private static func makeCachedImage(from cgImage: CGImage?, fallbackPath: String) -> NSImage {
        if let cgImage {
            return NSImage(cgImage: cgImage, size: NSSize(width: iconPointSize, height: iconPointSize))
        }
        return NSWorkspace.shared.icon(forFile: fallbackPath)
    }

    /// 在后台线程把系统大图（常见 512pt+）直接光栅化到 64×64 像素位图（@2x 32pt 清晰度），不依赖主线程 `lockFocus()`。
    private nonisolated static func renderDownscaledCGImage(for path: String) -> CGImage? {
        guard !Task.isCancelled else { return nil }
        let source = NSWorkspace.shared.icon(forFile: path)
        guard !Task.isCancelled else { return nil }
        let pixelSize = iconPixelSize
        var proposed = NSRect(origin: .zero, size: NSSize(width: pixelSize, height: pixelSize))
        guard let cgSource = source.cgImage(forProposedRect: &proposed, context: nil, hints: nil) else {
            return nil
        }
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo =
            CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard
            let context = CGContext(
                data: nil,
                width: pixelSize,
                height: pixelSize,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: bitmapInfo
            )
        else {
            return cgSource
        }
        context.interpolationQuality = .high
        context.draw(cgSource, in: CGRect(x: 0, y: 0, width: pixelSize, height: pixelSize))
        return context.makeImage() ?? cgSource
    }
}

/// 列表行专用的异步文件图标视图：命中缓存瞬时呈现，未命中时先占位再在后台加载回填，并按路径防旧图闪现。
struct FileIconView: View {
    let path: String
    let size: CGFloat
    var cornerRadius: CGFloat = 0

    @State private var loaded: (path: String, image: NSImage)?

    var body: some View {
        let image = (loaded?.path == path ? loaded?.image : nil) ?? FileIconCache.cachedIcon(for: path)
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                Color.clear
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .accessibilityHidden(true)
        .task(id: path) {
            if let cached = FileIconCache.cachedIcon(for: path) {
                loaded = (path, cached)
                return
            }
            guard let image = await FileIconCache.loadIcon(for: path), !Task.isCancelled else {
                return
            }
            loaded = (path, image)
        }
    }
}
