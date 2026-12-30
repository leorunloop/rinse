import Foundation

/// `~/Library/Application Support/Rinse` 下的轻量路径与原子写入辅助。
package enum AppSupportStore {
    /// Rinse 应用支持目录；系统目录不可用时返回 `nil`。
    package static var directoryURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Rinse", isDirectory: true)
    }

    /// 拼接 Rinse 应用支持目录下的文件路径。
    package static func fileURL(named filename: String) -> URL? {
        directoryURL?.appendingPathComponent(filename, isDirectory: false)
    }

    /// 自动创建父目录并原子写入文件。
    package static func writeAtomic(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try data.write(to: url, options: .atomic)
    }
}
