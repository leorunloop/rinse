import Testing

@testable import RinseContract
@testable import RinseUI

/// 空间初始入口态：三组常用目录解析（`~/Developer` 存在 vs 回退 `~/Music`）
/// 与轻量顶层项数统计。
@Suite struct SpaceQuickDirectoryTests {
    private let home = "/Users/tester"

    @Test func catalogHasThreeGroupsOfTwo() {
        let groups = SpaceQuickDirectoryCatalog.groups(homeDirectory: home) { path in
            path == "/Users/tester/Developer"
        }

        #expect(groups.map(\.id) == ["daily", "work", "media"])
        #expect(groups.map(\.title) == ["日常暂存", "工作与开发", "媒体素材"])
        #expect(groups.allSatisfy { $0.directories.count == 2 })
        #expect(groups.flatMap(\.directories).count == 6)
    }

    @Test func developerDirectoryWinsWhenItExists() {
        let groups = SpaceQuickDirectoryCatalog.groups(homeDirectory: home) { path in
            path == "/Users/tester/Developer"
        }

        let work = groups[1]
        let fourth = work.directories[1]
        #expect(fourth.id == "developer")
        #expect(fourth.title == "开发者目录")
        #expect(fourth.displayPath == "~/Developer")
        #expect(fourth.path == "/Users/tester/Developer")
        #expect(fourth.scope == .customPath("/Users/tester/Developer"))
    }

    @Test func musicIsTheFallbackWhenDeveloperIsMissing() {
        let groups = SpaceQuickDirectoryCatalog.groups(homeDirectory: home) { _ in false }

        let work = groups[1]
        let fallback = work.directories[1]
        #expect(fallback.id == "music")
        #expect(fallback.title == "音乐")
        #expect(fallback.displayPath == "~/Music")
        #expect(fallback.path == "/Users/tester/Music")
        #expect(fallback.scope == .customPath("/Users/tester/Music"))
    }

    @Test func fixedDirectoriesKeepOrderAndScopes() {
        let directories = SpaceQuickDirectoryCatalog.allDirectories(homeDirectory: "\(home)/") { _ in true }

        #expect(
            directories.map(\.id) == [
                "downloads", "desktop", "documents", "developer", "movies", "pictures",
            ])
        #expect(
            directories.map(\.displayPath) == [
                "~/Downloads", "~/Desktop", "~/Documents", "~/Developer", "~/Movies", "~/Pictures",
            ])
        #expect(directories[0].scope == .customPath("/Users/tester/Downloads"))
        #expect(directories[2].scope == .customPath("/Users/tester/Documents"))
        #expect(directories[1].title == "桌面")
        #expect(directories[4].title == "影片")
        #expect(directories[5].title == "图片")
    }

    @Test func trailingSlashOnHomeIsNormalized() {
        let groups = SpaceQuickDirectoryCatalog.groups(homeDirectory: "/Users/tester/") { path in
            path == "/Users/tester/Developer"
        }

        let directories = groups.flatMap(\.directories)
        #expect(directories[0].path == "/Users/tester/Downloads")
        #expect(directories[3].path == "/Users/tester/Developer")
    }

    @Test func catalogIsDeterministic() {
        let first = SpaceQuickDirectoryCatalog.allDirectories(homeDirectory: home) { _ in true }
        let second = SpaceQuickDirectoryCatalog.allDirectories(homeDirectory: home) { _ in true }
        #expect(first == second)
    }

    @Test func itemCounterIgnoresHiddenEntries() {
        let count = SpaceDirectoryItemCounter.count(atPath: "/tmp/any") { _ in
            [".DS_Store", ".git", "alpha", "beta"]
        }
        #expect(count == 2)
    }

    @Test func itemCounterReturnsNilOnFailure() {
        struct ListingFailed: Error {}
        let count = SpaceDirectoryItemCounter.count(atPath: "/tmp/any") { _ in
            throw ListingFailed()
        }
        #expect(count == nil)
    }
}
