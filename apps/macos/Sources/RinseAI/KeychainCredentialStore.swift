import Foundation
import RinseContract
import Security

/// 基于 macOS 钥匙串（Keychain）的 API Key 安全存储器。
///
/// 密钥仅存于当前设备登录钥匙串（`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`），
/// 不经 iCloud 钥匙串同步，绝不写入 `ai-config.json` 或日志。
package struct KeychainCredentialStore: AdvisorCredentialStore {
    /// 钥匙串错误类型。
    package enum StoreError: LocalizedError {
        /// 系统钥匙串接口返回非零状态码。
        case osStatus(OSStatus)

        package var errorDescription: String? {
            switch self {
            case .osStatus(let code):
                let detail = SecCopyErrorMessageString(code, nil) as String? ?? "状态码 \(code)"
                return "写入 macOS 钥匙串失败：\(detail)"
            }
        }
    }

    private let service: String

    package init(service: String = "io.rinse.app.ai.credentials") {
        self.service = service
    }

    package func loadKey(for providerID: String) -> String? {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: providerID,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne,
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    package func saveKey(_ key: String, for providerID: String) throws {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            try deleteKey(for: providerID)
            return
        }
        let data = Data(trimmed.utf8)
        let matchQuery: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: providerID,
        ]
        let attributes: [CFString: Any] = [
            kSecValueData: data,
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let updateStatus = SecItemUpdate(matchQuery as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }
        if updateStatus != errSecItemNotFound {
            throw StoreError.osStatus(updateStatus)
        }
        var insertQuery = matchQuery
        insertQuery[kSecValueData] = data
        insertQuery[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let addStatus = SecItemAdd(insertQuery as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw StoreError.osStatus(addStatus)
        }
    }

    package func deleteKey(for providerID: String) throws {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: providerID,
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw StoreError.osStatus(status)
        }
    }

    package func maskedKey(for providerID: String) -> String? {
        guard let raw = loadKey(for: providerID), !raw.isEmpty else {
            return nil
        }
        return Self.mask(raw)
    }

    /// 将原始密钥脱敏为首尾掩码形式，避免在界面与日志中暴露明文。
    package static func mask(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > 8 else {
            return String(repeating: "•", count: max(4, trimmed.count))
        }
        let prefix = trimmed.prefix(4)
        let suffix = trimmed.suffix(4)
        return "\(prefix)••••\(suffix)"
    }
}
