import Foundation
import RinseContract

/// 初始入口里一张可点击的常用目录。
package struct SpaceQuickDirectory: Identifiable, Equatable, Sendable {
    /// 稳定标识，用于视图状态与测试。
    package let id: String
    /// 目录显示名。
    package let title: String
    /// 绝对路径。
    package let path: String
    /// 以 `~` 开头的短路径，展示用。
    package let displayPath: String
    /// SF Symbol 名称。
    package let symbol: String
    /// 点击后发起的扫描范围。
    package let scope: SpaceScanScope
}

/// 常用目录按使用场景分组；中段每张浮卡对应一个分组。
package struct SpaceQuickDirectoryGroup: Identifiable, Equatable, Sendable {
    /// 稳定标识。
    package let id: String
    /// 分组小标题。
    package let title: String
    /// 组内目录，按展示顺序排列。
    package let directories: [SpaceQuickDirectory]
}

package enum SpaceQuickDirectoryCatalog {
    /// 默认主目录分组缓存：避免每次切回空间页在主线程重复调用 `fileExists`。
    package static let defaultGroups: [SpaceQuickDirectoryGroup] = groups()

    /// 三组共 6 个常用目录。`~/Developer` 不存在时回退为 `音乐 ~/Music`。
    package static func groups(
        homeDirectory: String = NSHomeDirectory(),
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> [SpaceQuickDirectoryGroup] {
        let home = trimmedHome(homeDirectory)
        return [
            SpaceQuickDirectoryGroup(
                id: "daily",
                title: "日常暂存",
                directories: [
                    make(
                        id: "downloads", title: "下载", component: "Downloads",
                        symbol: "arrow.down.circle", home: home),
                    make(
                        id: "desktop", title: "桌面", component: "Desktop",
                        symbol: "display", home: home),
                ]
            ),
            SpaceQuickDirectoryGroup(
                id: "work",
                title: "工作与开发",
                directories: [
                    make(
                        id: "documents", title: "文稿", component: "Documents",
                        symbol: "doc.text", home: home),
                    developmentDirectory(home: home, fileExists: fileExists),
                ]
            ),
            SpaceQuickDirectoryGroup(
                id: "media",
                title: "媒体素材",
                directories: [
                    make(
                        id: "movies", title: "影片", component: "Movies",
                        symbol: "film", home: home),
                    make(
                        id: "pictures", title: "图片", component: "Pictures",
                        symbol: "photo", home: home),
                ]
            ),
        ]
    }

    /// 6 个常用目录的扁平列表，便于视图层并发统计顶层项数。
    package static func allDirectories(
        homeDirectory: String = NSHomeDirectory(),
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> [SpaceQuickDirectory] {
        groups(homeDirectory: homeDirectory, fileExists: fileExists).flatMap(\.directories)
    }

    private static func make(
        id: String,
        title: String,
        component: String,
        symbol: String,
        home: String
    ) -> SpaceQuickDirectory {
        let path = join(home, component)
        return SpaceQuickDirectory(
            id: id,
            title: title,
            path: path,
            displayPath: "~/\(component)",
            symbol: symbol,
            scope: .customPath(path)
        )
    }

    private static func developmentDirectory(
        home: String,
        fileExists: (String) -> Bool
    ) -> SpaceQuickDirectory {
        let developerPath = join(home, "Developer")
        if fileExists(developerPath) {
            return SpaceQuickDirectory(
                id: "developer",
                title: "开发者目录",
                path: developerPath,
                displayPath: "~/Developer",
                symbol: "hammer",
                scope: .customPath(developerPath)
            )
        }
        let musicPath = join(home, "Music")
        return SpaceQuickDirectory(
            id: "music",
            title: "音乐",
            path: musicPath,
            displayPath: "~/Music",
            symbol: "music.note",
            scope: .customPath(musicPath)
        )
    }

    private static func trimmedHome(_ raw: String) -> String {
        var path = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while path.count > 1 && path.hasSuffix("/") {
            path.removeLast()
        }
        return path.isEmpty ? "/" : path
    }

    private static func join(_ home: String, _ component: String) -> String {
        home.hasSuffix("/") ? home + component : home + "/" + component
    }
}

/// 轻量只读的顶层项数统计：只读单层目录、忽略 `.` 开头的隐藏项，失败静默返回 `nil`。
package enum SpaceDirectoryItemCounter {
    package static func count(
        atPath path: String,
        listing: (String) throws -> [String] = {
            try FileManager.default.contentsOfDirectory(atPath: $0)
        }
    ) -> Int? {
        do {
            let names = try listing(path)
            return names.reduce(into: 0) { total, name in
                if !name.hasPrefix(".") {
                    total += 1
                }
            }
        } catch {
            return nil
        }
    }

    /// 并发读取多个常用目录的顶层可见项数，供空间首页一次性填充缓存。
    package static func loadCounts(
        for groups: [SpaceQuickDirectoryGroup]
    ) async -> [String: Int] {
        let paths = groups.flatMap { $0.directories.map(\.path) }
        return await withTaskGroup(of: (String, Int?).self) { group in
            for path in paths {
                group.addTask(priority: .utility) {
                    (path, count(atPath: path))
                }
            }
            var result: [String: Int] = [:]
            for await (path, itemCount) in group {
                if let itemCount {
                    result[path] = itemCount
                }
            }
            return result
        }
    }
}

extension SpaceViewModel {
    /// 首次进入空间首页时并发加载 6 个常用目录的顶层项数并缓存。
    package func loadQuickDirectoryItemCountsIfNeeded(
        for groups: [SpaceQuickDirectoryGroup]
    ) async {
        guard quickDirectoryItemCounts.isEmpty else { return }
        quickDirectoryItemCounts = await SpaceDirectoryItemCounter.loadCounts(for: groups)
    }
}
