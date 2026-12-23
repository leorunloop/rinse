import Foundation
import RinseContract

/// 非敏感顾问配置持久化存储：落在 `$HOME/Library/Application Support/Rinse/ai-config.json`。
///
/// 写入使用原子替换，且绝不包含任何 API Key。
package struct FileAdvisorConfigStore: AdvisorConfigStore {
    private let fileURL: URL

    package init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let support =
                FileManager.default.urls(
                    for: .applicationSupportDirectory,
                    in: .userDomainMask
                ).first ?? FileManager.default.homeDirectoryForCurrentUser
            self.fileURL =
                support
                .appendingPathComponent("Rinse", isDirectory: true)
                .appendingPathComponent("ai-config.json", isDirectory: false)
        }
    }

    package func load() -> AdvisorConfig {
        guard let data = try? Data(contentsOf: fileURL) else {
            return .default
        }
        let decoder = JSONDecoder()
        guard let decoded = try? decoder.decode(AdvisorConfig.self, from: data) else {
            return .default
        }
        return normalize(decoded)
    }

    package func save(_ config: AdvisorConfig) throws {
        let normalized = normalize(config)
        let directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(normalized)
        try data.write(to: fileURL, options: [.atomic])
    }

    private func normalize(_ raw: AdvisorConfig) -> AdvisorConfig {
        var config = raw
        if config.activeProviderID != AdvisorConfig.offlineProviderID,
            !config.providers.contains(where: { $0.id == config.activeProviderID })
        {
            config.activeProviderID = AdvisorConfig.offlineProviderID
        }
        for index in config.providers.indices {
            config.providers[index].timeoutSeconds = min(
                max(config.providers[index].timeoutSeconds, 5),
                180
            )
        }
        return config
    }
}
