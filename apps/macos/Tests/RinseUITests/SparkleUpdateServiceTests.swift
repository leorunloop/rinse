import Foundation
import RinseContract
import Testing

@testable import RinseUI

/// Appcast 解析、版本比对、过滤与本地 Info.plist 读取。
@Suite struct SparkleUpdateServiceTests {
    private static let enclosedAppcast = """
        <?xml version="1.0" encoding="utf-8"?>
        <rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
          <channel>
            <item>
              <title>Version 2.1.0</title>
              <enclosure url="https://example.com/App-2.1.0.dmg"
                         sparkle:version="2100" sparkle:shortVersionString="2.1.0" />
              <sparkle:minimumSystemVersion>11.0</sparkle:minimumSystemVersion>
              <description><![CDATA[<p>修复若干 &amp; 崩溃</p><ul><li>更快</li></ul>]]></description>
              <sparkle:releaseNotesLink>https://example.com/notes</sparkle:releaseNotesLink>
            </item>
          </channel>
        </rss>
        """

    private static let childElementAppcast = """
        <?xml version="1.0" encoding="utf-8"?>
        <rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
          <channel>
            <item>
              <sparkle:shortVersionString>3.4</sparkle:shortVersionString>
              <sparkle:version>340</sparkle:version>
              <sparkle:channel>beta</sparkle:channel>
              <enclosure url="https://example.com/App-3.4.zip" />
            </item>
          </channel>
        </rss>
        """

    @Test func parsesEnclosureAttributesAndNormalizesHTML() {
        let items = SystemSparkleUpdateService.parseAppcast(Data(Self.enclosedAppcast.utf8))
        #expect(items.count == 1)
        let item = items.first
        #expect(item?.shortVersion == "2.1.0")
        #expect(item?.version == "2100")
        #expect(item?.minimumSystemVersion == "11.0")
        #expect(item?.downloadURL == URL(string: "https://example.com/App-2.1.0.dmg"))
        #expect(item?.releaseNotesLink == URL(string: "https://example.com/notes"))
        #expect(item?.releaseNotesText == "修复若干 & 崩溃 更快")
        #expect(item?.channel == nil)
    }

    @Test func parsesChildElementVariants() {
        let items = SystemSparkleUpdateService.parseAppcast(Data(Self.childElementAppcast.utf8))
        #expect(items.count == 1)
        #expect(items.first?.shortVersion == "3.4")
        #expect(items.first?.version == "340")
        #expect(items.first?.channel == "beta")
        #expect(items.first?.downloadURL == URL(string: "https://example.com/App-3.4.zip"))
        #expect(SystemSparkleUpdateService.parseAppcast(Data("not xml".utf8)).isEmpty)
    }

    @Test func comparesNumericVersionsBySegment() {
        #expect(SystemSparkleUpdateService.compareVersion("1.10.0", "1.9.2") == 1)
        #expect(SystemSparkleUpdateService.compareVersion("1.9.2", "1.10.0") == -1)
        #expect(SystemSparkleUpdateService.compareVersion("2.0", "2.0.0") == 0)
        #expect(SystemSparkleUpdateService.compareVersion("1.2.3", "1.2") == 1)
    }

    @Test func picksNewestEligibleItemAndFiltersChannelsAndSystem() {
        let system = OperatingSystemVersion(majorVersion: 14, minorVersion: 0, patchVersion: 0)
        let items = [
            makeItem(short: "1.9.2", build: "1900", minimum: nil, channel: nil),
            makeItem(short: "1.10.0", build: "1100", minimum: "12.0", channel: nil),
            makeItem(short: "2.0.0", build: "2000", minimum: "15.0", channel: nil),
            makeItem(short: "3.0.0", build: "3000", minimum: nil, channel: "beta"),
        ]

        let stable = SystemSparkleUpdateService.bestUpdate(
            in: items,
            localShortVersion: "1.9.2",
            localBuildVersion: nil,
            systemVersion: system
        )
        #expect(stable?.shortVersion == "1.10.0")

        let prerelease = SystemSparkleUpdateService.bestUpdate(
            in: items,
            localShortVersion: "1.9.2-beta",
            localBuildVersion: nil,
            systemVersion: system
        )
        #expect(prerelease?.shortVersion == "3.0.0")
    }

    @Test func prefersBuildNumberWhenBothSidesAreNumeric() {
        let system = OperatingSystemVersion(majorVersion: 14, minorVersion: 0, patchVersion: 0)
        let items = [
            makeItem(short: "9.9.9", build: "101", minimum: nil, channel: nil),
            makeItem(short: "1.0.1", build: "202", minimum: nil, channel: nil),
        ]
        let selected = SystemSparkleUpdateService.bestUpdate(
            in: items,
            localShortVersion: "1.0.0",
            localBuildVersion: "100",
            systemVersion: system
        )
        #expect(selected?.version == "202")
    }

    @Test func returnsNilWhenNoItemIsStrictlyNewer() {
        let system = OperatingSystemVersion(majorVersion: 14, minorVersion: 0, patchVersion: 0)
        let items = [makeItem(short: "2.0", build: "200", minimum: nil, channel: nil)]
        let selected = SystemSparkleUpdateService.bestUpdate(
            in: items,
            localShortVersion: "2.0",
            localBuildVersion: "200",
            systemVersion: system
        )
        #expect(selected == nil)
    }

    @Test func doesNotConfusePrereleaseOrMissingRemoteBuild() {
        let system = OperatingSystemVersion(majorVersion: 14, minorVersion: 0, patchVersion: 0)
        let olderThanBeta = [makeItem(short: "1.9.1", build: nil, minimum: nil, channel: nil)]
        #expect(
            SystemSparkleUpdateService.bestUpdate(
                in: olderThanBeta,
                localShortVersion: "1.9.2-beta",
                localBuildVersion: nil,
                systemVersion: system
            ) == nil
        )

        let releaseForBeta = [makeItem(short: "1.9.2", build: nil, minimum: nil, channel: nil)]
        #expect(
            SystemSparkleUpdateService.bestUpdate(
                in: releaseForBeta,
                localShortVersion: "1.9.2-beta",
                localBuildVersion: nil,
                systemVersion: system
            )?.shortVersion == "1.9.2"
        )

        let shortOnlyRemote = [makeItem(short: "2.0.0", build: nil, minimum: nil, channel: nil)]
        #expect(
            SystemSparkleUpdateService.bestUpdate(
                in: shortOnlyRemote,
                localShortVersion: "1.0.0",
                localBuildVersion: "100",
                systemVersion: system
            )?.shortVersion == "2.0.0"
        )
    }

    @Test func readsFeedURLFromRealInfoPlistAndRejectsUnsupportedScheme() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let contents = root.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        try writePlist(
            to: contents.appendingPathComponent("Info.plist"),
            values: [
                "SUFeedURL": "https://example.com/appcast.xml",
                "CFBundleShortVersionString": "1.2.3",
                "CFBundleVersion": "123",
            ]
        )
        let metadata = SystemSparkleUpdateService.readMetadata(path: root.path)
        #expect(metadata?.feedURL == URL(string: "https://example.com/appcast.xml"))
        #expect(metadata?.shortVersion == "1.2.3")
        #expect(metadata?.buildVersion == "123")

        try writePlist(
            to: contents.appendingPathComponent("Info.plist"),
            values: ["SUFeedURL": "file:///tmp/appcast.xml"]
        )
        #expect(SystemSparkleUpdateService.readMetadata(path: root.path) == nil)
    }

    private func makeItem(
        short: String?,
        build: String?,
        minimum: String?,
        channel: String?
    ) -> SparkleAppcastItem {
        SparkleAppcastItem(
            shortVersion: short,
            version: build,
            minimumSystemVersion: minimum,
            channel: channel,
            releaseNotesLink: nil,
            releaseNotesText: nil,
            downloadURL: nil
        )
    }

    private func writePlist(to url: URL, values: [String: String]) throws {
        let data = try PropertyListSerialization.data(fromPropertyList: values, format: .xml, options: 0)
        try data.write(to: url)
    }
}
