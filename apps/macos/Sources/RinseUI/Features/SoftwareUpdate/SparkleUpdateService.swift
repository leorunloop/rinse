import Foundation
import RinseContract

/// 一条 Appcast 中的候选版本记录。
package struct SparkleAppcastItem: Equatable, Sendable {
    /// `sparkle:shortVersionString`，人类可读版本。
    package let shortVersion: String?
    /// `sparkle:version`，通常是构建号。
    package let version: String?
    /// `sparkle:minimumSystemVersion`。
    package let minimumSystemVersion: String?
    /// `sparkle:channel`；非空表示预发布渠道。
    package let channel: String?
    /// `sparkle:releaseNotesLink`。
    package let releaseNotesLink: URL?
    /// `<description>` 去除 HTML 后的纯文本摘要。
    package let releaseNotesText: String?
    /// `<enclosure url>`，新版本下载地址。
    package let downloadURL: URL?
}

/// 单个应用的 Sparkle 检查结果。
package enum SparkleCheckOutcome: Equatable, Sendable {
    /// 发现严格高于本地版本的新版本。
    case updateAvailable(SparkleUpdateInfo)
    /// 已有 Appcast，但没有新版本。
    case upToDate
    /// 本地 `Info.plist` 没有合法 `SUFeedURL`。
    case notSparkle
    /// 读取、拉取或解析失败；只影响该应用。
    case failed(String)
}

/// 一条可直接写入更新行的 Sparkle 结果。
package struct SparkleUpdateInfo: Equatable, Sendable {
    /// 新版本展示版本号。
    package let targetVersion: String
    /// 更新日志摘要。
    package let releaseNotesSummary: String?
    /// 更新日志链接。
    package let releaseNotesURL: URL?
    /// 新版本下载链接。
    package let downloadURL: URL?
}

/// Sparkle 检查入口，便于单测注入假实现。
package protocol SparkleUpdating: Sendable {
    /// 以应用 id 为键返回检查结果。
    func checkUpdates(for apps: [InstalledApp]) async -> [String: SparkleCheckOutcome]
}

/// 本地读取的 Sparkle 元数据。
package struct SparkleLocalMetadata: Equatable, Sendable {
    package let feedURL: URL
    package let shortVersion: String?
    package let buildVersion: String?
}

/// 读取 `Info.plist`、限并发拉取 Appcast 并选出新版本的默认实现。
package final class SystemSparkleUpdateService: SparkleUpdating, @unchecked Sendable {
    /// 同时进行的 Appcast 请求上限。
    package static let maxConcurrentFeeds = 6

    private let session: URLSession

    package init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        session = URLSession(configuration: configuration)
    }

    deinit {
        session.finishTasksAndInvalidate()
    }

    package func checkUpdates(for apps: [InstalledApp]) async -> [String: SparkleCheckOutcome] {
        let directs = apps.filter { $0.source == .direct }
        let feeds = await loadFeeds(for: directs)
        var outcomes: [String: SparkleCheckOutcome] = [:]
        for app in directs where feeds[app.id] == nil {
            outcomes[app.id] = .notSparkle
        }
        let entries = directs.compactMap { app in feeds[app.id].map { (app, $0) } }
        await withTaskGroup(of: (String, SparkleCheckOutcome).self) { group in
            var cursor = 0
            var inFlight = 0
            func addNext() {
                while cursor < entries.count, inFlight < Self.maxConcurrentFeeds {
                    let (app, metadata) = entries[cursor]
                    cursor += 1
                    inFlight += 1
                    group.addTask { (app.id, await self.evaluate(app, metadata: metadata)) }
                }
            }
            addNext()
            for await (id, outcome) in group {
                outcomes[id] = outcome
                inFlight -= 1
                addNext()
            }
        }
        return outcomes
    }

    /// 并发读取直装应用的 `Info.plist`；无合法 feed 的不进入结果。
    private func loadFeeds(for apps: [InstalledApp]) async -> [String: SparkleLocalMetadata] {
        await withTaskGroup(of: (String, SparkleLocalMetadata?).self) { group in
            for app in apps {
                group.addTask { (app.id, Self.readMetadata(path: app.path)) }
            }
            var feeds: [String: SparkleLocalMetadata] = [:]
            for await (id, metadata) in group {
                if let metadata {
                    feeds[id] = metadata
                }
            }
            return feeds
        }
    }

    private func evaluate(_ app: InstalledApp, metadata: SparkleLocalMetadata) async -> SparkleCheckOutcome {
        do {
            let (data, response) = try await session.data(from: metadata.feedURL)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                return .failed("HTTP \(http.statusCode)")
            }
            let items = Self.parseAppcast(data)
            let localShort = metadata.shortVersion ?? app.version
            let selected = Self.bestUpdate(
                in: items,
                localShortVersion: localShort,
                localBuildVersion: metadata.buildVersion,
                systemVersion: ProcessInfo.processInfo.operatingSystemVersion
            )
            guard let selected else { return .upToDate }
            let target = selected.shortVersion ?? selected.version ?? localShort
            return .updateAvailable(
                SparkleUpdateInfo(
                    targetVersion: target,
                    releaseNotesSummary: selected.releaseNotesText,
                    releaseNotesURL: selected.releaseNotesLink,
                    downloadURL: selected.downloadURL
                )
            )
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    /// 读取 `Contents/Info.plist` 的 `SUFeedURL` 与版本字段；仅接受 http/https。
    package static func readMetadata(path: String) -> SparkleLocalMetadata? {
        let plistURL = URL(fileURLWithPath: path).appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: plistURL),
            let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
            let feedURL = httpURL(from: plist["SUFeedURL"] as? String)
        else { return nil }
        return SparkleLocalMetadata(
            feedURL: feedURL,
            shortVersion: plist["CFBundleShortVersionString"] as? String,
            buildVersion: plist["CFBundleVersion"] as? String
        )
    }

    // MARK: Appcast 解析与比对

    /// 解析 Appcast；同时兼容 `<enclosure>` 属性与 `<item>` 子元素写法。
    package static func parseAppcast(_ data: Data) -> [SparkleAppcastItem] {
        let parser = XMLParser(data: data)
        let delegate = AppcastParserDelegate()
        parser.delegate = delegate
        guard parser.parse() else { return [] }
        return delegate.items
    }

    /// 选择严格高于本地版本的最新条目，并过滤系统版本与预发布通道。
    package static func bestUpdate(
        in items: [SparkleAppcastItem],
        localShortVersion: String,
        localBuildVersion: String?,
        systemVersion: OperatingSystemVersion
    ) -> SparkleAppcastItem? {
        let currentSystem = "\(systemVersion.majorVersion).\(systemVersion.minorVersion).\(systemVersion.patchVersion)"
        let localIsPrerelease = containsPrerelease(localShortVersion)
        let localBuild = localBuildVersion?.isNumericDottedVersion == true ? localBuildVersion : nil

        let eligible = items.filter { item in
            if let minimum = item.minimumSystemVersion, minimum.isNumericDottedVersion,
                compareVersion(currentSystem, minimum) < 0
            {
                return false
            }
            if let channel = item.channel, !channel.isEmpty, !localIsPrerelease {
                return false
            }
            return isNewer(item, localShort: localShortVersion, localBuild: localBuild)
        }

        return eligible.max { lhs, rhs in
            if let lb = lhs.version, let rb = rhs.version,
                lb.isNumericDottedVersion, rb.isNumericDottedVersion
            {
                return compareVersion(lb, rb) < 0
            }
            let ls = lhs.shortVersion ?? lhs.version ?? ""
            let rs = rhs.shortVersion ?? rhs.version ?? ""
            return compareVersion(ls, rs) < 0
        }
    }

    /// 逐条判断候选是否严格新于本地：仅当双方都有纯数字构建号时按构建号比，否则统一按展示版本比。
    private static func isNewer(
        _ item: SparkleAppcastItem,
        localShort: String,
        localBuild: String?
    ) -> Bool {
        if let localBuild, let remoteBuild = item.version, remoteBuild.isNumericDottedVersion {
            return compareVersion(remoteBuild, localBuild) > 0
        }
        guard let remoteShort = item.shortVersion ?? item.version,
            !numericSegments(remoteShort).isEmpty
        else { return false }
        let order = compareVersion(remoteShort, localShort)
        if order != 0 { return order > 0 }
        return containsPrerelease(localShort) && !containsPrerelease(remoteShort)
    }

    /// 段式数字比较：`1.10.0` 大于 `1.9.2`，每段取开头数字前缀，缺失段按 0 处理。
    /// Sparkle Appcast 常见四段版本或非标准构建号，因此单独按数字段比较，不直接复用 `SemanticVersion`。
    package static func compareVersion(_ lhs: String, _ rhs: String) -> Int {
        let left = numericSegments(lhs)
        let right = numericSegments(rhs)
        let count = max(left.count, right.count)
        for index in 0..<count {
            let l = index < left.count ? left[index] : 0
            let r = index < right.count ? right[index] : 0
            if l != r { return l > r ? 1 : -1 }
        }
        return 0
    }

    private static func numericSegments(_ version: String) -> [Int] {
        version.split(separator: ".").compactMap { segment in
            let digits = segment.prefix(while: \.isNumber)
            return digits.isEmpty ? nil : Int(digits)
        }
    }

    /// 本地版本含字母或连字符视为预发布，允许接收非默认通道。
    package static func containsPrerelease(_ version: String) -> Bool {
        version.contains { !$0.isNumber && $0 != "." }
    }

    /// 去除简单 HTML 标签并合并空白，得到可读摘要。
    package static func plainText(fromHTML html: String) -> String {
        let stripped = html.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        let decoded =
            stripped
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
        return decoded.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    fileprivate static func httpURL(from raw: String?) -> URL? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
            !trimmed.isEmpty,
            let url = URL(string: trimmed),
            let scheme = url.scheme?.lowercased(),
            scheme == "http" || scheme == "https"
        else { return nil }
        return url
    }
}

/// 收集 `<item>` 的 XMLParser 代理。
private final class AppcastParserDelegate: NSObject, XMLParserDelegate {
    var items: [SparkleAppcastItem] = []

    private struct Builder {
        var shortVersion: String?
        var version: String?
        var minimumSystemVersion: String?
        var channel: String?
        var releaseNotesLink: String?
        var description: String?
        var downloadURL: String?
    }

    private enum Field {
        case shortVersion
        case version
        case minimumSystemVersion
        case channel
        case releaseNotesLink
        case description
    }

    private var builder: Builder?
    private var currentField: Field?
    private var buffer = ""

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let name = elementName.lowercased()
        if name == "item" {
            builder = Builder()
            return
        }
        guard builder != nil else { return }
        switch name {
        case "enclosure":
            guard var current = builder else { return }
            let attributes = Dictionary(attributeDict.map { ($0.key.lowercased(), $0.value) }) { first, _ in first }
            current.downloadURL = attributes["url"] ?? current.downloadURL
            current.version = attributes["sparkle:version"] ?? attributes["version"] ?? current.version
            current.shortVersion =
                attributes["sparkle:shortversionstring"] ?? attributes["shortversionstring"]
                ?? current.shortVersion
            builder = current
        case "sparkle:shortversionstring", "shortversionstring":
            begin(.shortVersion)
        case "sparkle:version":
            begin(.version)
        case "sparkle:minimumsystemversion":
            begin(.minimumSystemVersion)
        case "sparkle:channel":
            begin(.channel)
        case "sparkle:releasenoteslink":
            begin(.releaseNotesLink)
        case "description":
            begin(.description)
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard currentField != nil else { return }
        buffer += string
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let name = elementName.lowercased()
        if name == "item" {
            if let builder {
                items.append(
                    SparkleAppcastItem(
                        shortVersion: trim(builder.shortVersion),
                        version: trim(builder.version),
                        minimumSystemVersion: trim(builder.minimumSystemVersion),
                        channel: trim(builder.channel),
                        releaseNotesLink: SystemSparkleUpdateService.httpURL(from: builder.releaseNotesLink),
                        releaseNotesText: builder.description.map {
                            SystemSparkleUpdateService.plainText(fromHTML: $0)
                        }.flatMap { $0.isEmpty ? nil : $0 },
                        downloadURL: SystemSparkleUpdateService.httpURL(from: builder.downloadURL)
                    )
                )
            }
            builder = nil
            return
        }
        guard let currentField else { return }
        let text = buffer
        buffer = ""
        self.currentField = nil
        switch currentField {
        case .shortVersion: builder?.shortVersion = text
        case .version: builder?.version = text
        case .minimumSystemVersion: builder?.minimumSystemVersion = text
        case .channel: builder?.channel = text
        case .releaseNotesLink: builder?.releaseNotesLink = text
        case .description: builder?.description = text
        }
    }

    private func begin(_ field: Field) {
        currentField = field
        buffer = ""
    }

    private func trim(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }
}

private extension String {
    /// 纯数字或点分数字，用于判断能否做纯构建号比较。
    var isNumericDottedVersion: Bool {
        !isEmpty && allSatisfy { $0.isNumber || $0 == "." }
    }
}
