import CryptoKit
import Foundation

/// 语义化版本号（`major.minor.patch`），按数值顺序比较。
package struct SemanticVersion: Comparable, Equatable, Hashable, Sendable, CustomStringConvertible {
    package let major: Int
    package let minor: Int
    package let patch: Int

    package var description: String {
        "\(major).\(minor).\(patch)"
    }

    package init(major: Int, minor: Int, patch: Int) {
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    /// 解析 `"0.1.14"` 或 `"v0.1.14"`；`"dev"` 与非法格式返回 `nil`。
    package init?(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let stripped: Substring =
            if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
                trimmed.dropFirst()
            } else {
                trimmed[...]
            }
        let parts = stripped.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        guard
            let major = Self.parseComponent(parts[0]),
            let minor = Self.parseComponent(parts[1]),
            let patch = Self.parseComponent(parts[2])
        else { return nil }
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    package static func < (lhs: Self, rhs: Self) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        return lhs.patch < rhs.patch
    }

    private static func parseComponent(_ part: Substring) -> Int? {
        guard !part.isEmpty, part.allSatisfy({ $0.isASCII && $0.isNumber }) else {
            return nil
        }
        return Int(part)
    }
}

/// GitHub Release 下的单个发行资产描述。
package struct GitHubReleaseAsset: Codable, Equatable, Sendable {
    package let name: String
    package let size: UInt64
    package let browserDownloadURL: URL
    package let digest: String?

    enum CodingKeys: String, CodingKey {
        case name
        case size
        case browserDownloadURL = "browser_download_url"
        case digest
    }

    package init(
        name: String,
        size: UInt64,
        browserDownloadURL: URL,
        digest: String? = nil
    ) {
        self.name = name
        self.size = size
        self.browserDownloadURL = browserDownloadURL
        self.digest = digest
    }
}

/// GitHub `/releases/latest` 响应模型。
package struct GitHubRelease: Codable, Equatable, Sendable {
    package let tagName: String
    package let name: String?
    package let body: String?
    package let htmlURL: URL
    package let publishedAt: String?
    package let assets: [GitHubReleaseAsset]

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case name
        case body
        case htmlURL = "html_url"
        case publishedAt = "published_at"
        case assets
    }

    package init(
        tagName: String,
        name: String? = nil,
        body: String? = nil,
        htmlURL: URL,
        publishedAt: String? = nil,
        assets: [GitHubReleaseAsset] = []
    ) {
        self.tagName = tagName
        self.name = name
        self.body = body
        self.htmlURL = htmlURL
        self.publishedAt = publishedAt
        self.assets = assets
    }
}

/// 安装包资产筛选结果：主安装包与可选的 `checksums.txt` 地址。
package struct AppUpdateAssetSelection: Equatable, Sendable {
    package let packageAsset: GitHubReleaseAsset?
    package let checksumsURL: URL?

    package init(packageAsset: GitHubReleaseAsset?, checksumsURL: URL?) {
        self.packageAsset = packageAsset
        self.checksumsURL = checksumsURL
    }
}

/// 按当前 macOS 架构与优先级从 Release 资产中挑选安装包及校验清单。
package enum AppUpdateAssetSelector {
    /// 当前运行架构标识。
    package static var currentArchitecture: String {
        #if arch(arm64)
            "arm64"
        #elseif arch(x86_64)
            "x86_64"
        #else
            "unknown"
        #endif
    }

    /// 按优先级匹配安装包并提取 `checksums.txt`：
    /// 1. `macos-<arch>` + `.dmg`
    /// 2. `universal` + `.dmg`
    /// 3. 任意 `.dmg`
    /// 4. `macos-<arch>` + `.zip`
    /// 5. 任意 `.zip`（排除 `Source code`）
    package static func select(
        from assets: [GitHubReleaseAsset],
        architecture: String = currentArchitecture
    ) -> AppUpdateAssetSelection {
        let checksumsURL = assets.first {
            $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "checksums.txt"
        }?.browserDownloadURL

        let archToken = "macos-\(architecture.lowercased())"
        let candidates = assets.filter { asset in
            !asset.name.localizedCaseInsensitiveContains("source code")
        }

        let matched =
            candidates.first { isDMG($0) && $0.name.lowercased().contains(archToken) }
            ?? candidates.first { isDMG($0) && $0.name.lowercased().contains("universal") }
            ?? candidates.first { isDMG($0) }
            ?? candidates.first { isZIP($0) && $0.name.lowercased().contains(archToken) }
            ?? candidates.first { isZIP($0) }

        return AppUpdateAssetSelection(packageAsset: matched, checksumsURL: checksumsURL)
    }

    private static func isDMG(_ asset: GitHubReleaseAsset) -> Bool {
        asset.name.lowercased().hasSuffix(".dmg")
    }

    private static func isZIP(_ asset: GitHubReleaseAsset) -> Bool {
        asset.name.lowercased().hasSuffix(".zip")
    }
}

/// SHA-256 摘要解析与流式校验工具。
package enum AppUpdateChecksum {
    private static let streamChunkBytes = 262_144

    /// 剥离可选 `sha256:` 前缀并校验是否为小写 64 位十六进制串。
    package static func parseDigest(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let hex = normalized.hasPrefix("sha256:") ? String(normalized.dropFirst(7)) : normalized
        return isValidSHA256Hex(hex) ? hex : nil
    }

    /// 解析 `shasum -a 256` 文本中指定文件对应的 SHA-256 十六进制串。
    package static func parseChecksumsFile(_ text: String, filename: String) -> String? {
        let targetName = URL(fileURLWithPath: filename).lastPathComponent
        var basenameMatch: String?

        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard line.count > 65, !line.hasPrefix("#") else { continue }
            let hashPart = String(line.prefix(64)).lowercased()
            guard isValidSHA256Hex(hashPart) else { continue }

            let afterHash = line.dropFirst(64)
            guard let separator = afterHash.first, separator == " " || separator == "\t" else {
                continue
            }
            var entryName = String(afterHash.drop { $0 == " " || $0 == "\t" })
            if entryName.hasPrefix("*") {
                entryName.removeFirst()
            }
            if entryName.hasPrefix("./") {
                entryName.removeFirst(2)
            }
            if entryName == filename {
                return hashPart
            }
            if basenameMatch == nil, URL(fileURLWithPath: entryName).lastPathComponent == targetName {
                basenameMatch = hashPart
            }
        }
        return basenameMatch
    }

    /// 以固定块大小流式计算文件 SHA-256 十六进制摘要，不整文件读入内存。
    package static func sha256Hex(fileURL: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = try autoreleasepool {
                try handle.read(upToCount: streamChunkBytes)
            }
            guard let chunk, !chunk.isEmpty else { break }
            hasher.update(data: chunk)
        }
        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func isValidSHA256Hex(_ hex: String) -> Bool {
        guard hex.count == 64 else { return false }
        return hex.allSatisfy { ch in
            (ch >= "0" && ch <= "9") || (ch >= "a" && ch <= "f")
        }
    }
}

/// 面向界面的可展示版本发布详情。
package struct AppUpdateReleaseInfo: Equatable, Sendable {
    package let currentVersion: String
    package let latestVersion: String
    package let tagName: String
    package let title: String
    package let releaseNotes: String
    package let publishedAt: String?
    package let htmlURL: URL
    package let asset: GitHubReleaseAsset?
    package let checksumsURL: URL?
    package let expectedSHA256: String?

    package init(
        currentVersion: String,
        latestVersion: String,
        tagName: String,
        title: String,
        releaseNotes: String,
        publishedAt: String? = nil,
        htmlURL: URL,
        asset: GitHubReleaseAsset? = nil,
        checksumsURL: URL? = nil,
        expectedSHA256: String? = nil
    ) {
        self.currentVersion = currentVersion
        self.latestVersion = latestVersion
        self.tagName = tagName
        self.title = title
        self.releaseNotes = releaseNotes
        self.publishedAt = publishedAt
        self.htmlURL = htmlURL
        self.asset = asset
        self.checksumsURL = checksumsURL
        self.expectedSHA256 = expectedSHA256
    }

    package static func from(
        release: GitHubRelease,
        currentVersion: String,
        architecture: String = AppUpdateAssetSelector.currentArchitecture
    ) -> AppUpdateReleaseInfo {
        let selection = AppUpdateAssetSelector.select(from: release.assets, architecture: architecture)
        let parsedLatest = SemanticVersion(release.tagName)?.description
        let trimmedTag = release.tagName.trimmingCharacters(in: .whitespacesAndNewlines)
        let latestVersion =
            parsedLatest
            ?? (trimmedTag.hasPrefix("v") || trimmedTag.hasPrefix("V") ? String(trimmedTag.dropFirst()) : trimmedTag)
        let trimmedTitle = release.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let trimmedBody = release.body?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        return AppUpdateReleaseInfo(
            currentVersion: currentVersion,
            latestVersion: latestVersion,
            tagName: release.tagName,
            title: trimmedTitle.isEmpty ? release.tagName : trimmedTitle,
            releaseNotes: trimmedBody.isEmpty ? "本次发布未附带更新说明。" : trimmedBody,
            publishedAt: release.publishedAt,
            htmlURL: release.htmlURL,
            asset: selection.packageAsset,
            checksumsURL: selection.checksumsURL,
            expectedSHA256: AppUpdateChecksum.parseDigest(selection.packageAsset?.digest)
        )
    }
}

/// 下载进度快照。
package struct AppUpdateDownloadProgress: Equatable, Sendable {
    package let receivedBytes: UInt64
    package let expectedBytes: UInt64?
    package let fractionCompleted: Double?

    package init(receivedBytes: UInt64, expectedBytes: UInt64?, fractionCompleted: Double?) {
        self.receivedBytes = receivedBytes
        self.expectedBytes = expectedBytes
        self.fractionCompleted = fractionCompleted
    }
}
