import Foundation

/// 契约载荷与 JSON 之间的转换：键名的写法与格式版本的核对只在这一处。
package enum ContractCodec {
    /// 本 App 认识的 `schema_version`，即 `rinse-core` 的 `SCHEMA_VERSION`。
    ///
    /// 这个数只在破坏性变更时递增（删字段、改含义、枚举增删都算，加字段不算），
    /// 所以别的版本一律不解码：不是字段对不上，就是字段的含义变了。
    package static let supportedSchemaVersion = 2

    /// 把内核返回的 JSON 解码成 `Payload`。
    ///
    /// - Throws: ``ContractError``。
    package static func decode<Payload: Decodable>(_ type: Payload.Type, from json: Data) throws -> Payload {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        do {
            return try decoder.decode(Versioned<Payload>.self, from: json).payload
        } catch let error as ContractError {
            throw error
        } catch {
            throw ContractError.undecodablePayload(error)
        }
    }

    /// 把不带 `schema_version` 的数组载荷解码成模型。
    ///
    /// 列表接口（例如已安装应用）没有顶层版本字段；格式版本由调用入口保证。
    package static func decodeUnversioned<Payload: Decodable>(
        _ type: Payload.Type,
        from json: Data
    ) throws -> Payload {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        do {
            return try decoder.decode(type, from: json)
        } catch {
            throw ContractError.undecodablePayload(error)
        }
    }

    /// 把请求编码成 JSON。
    ///
    /// - Throws: ``ContractError``。
    package static func encode(_ request: some Encodable) throws -> Data {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        // 键的顺序不属于契约；固定下来只是让同一个请求每次都是同一段文本。
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        do {
            return try encoder.encode(request)
        } catch {
            throw ContractError.unencodableRequest(error)
        }
    }
}

/// 载荷与本 App 的模型对不上。
package enum ContractError: LocalizedError {
    /// 载荷的格式版本不是本 App 认识的那个。
    case unsupportedSchemaVersion(found: Int, supported: Int)
    /// 载荷不是合法的 JSON，或者缺字段、类型不符。
    case undecodablePayload(any Error)
    /// 请求无法编码成 JSON。
    case unencodableRequest(any Error)

    /// 给人看的中文说明：说清哪一步失败、下一步该怎么做。
    package var errorDescription: String? {
        switch self {
        case .unsupportedSchemaVersion(let found, let supported):
            return "内核返回的数据格式版本是 \(found)，本 App 只认识 \(supported)，请重新构建"
        case .undecodablePayload(let error):
            return "解析内核返回的数据失败：\(error)"
        case .unencodableRequest(let error):
            return "请求编码失败：\(error)"
        }
    }
}

/// 带格式版本的载荷：先核对版本，再解码其余字段。
///
/// 顺序是有意的：版本对不上时报出来的是「版本不对」，而不是某个字段缺失。
private struct Versioned<Payload: Decodable>: Decodable {
    let payload: Payload

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
    }

    init(from decoder: any Decoder) throws {
        let found = try decoder.container(keyedBy: CodingKeys.self).decode(Int.self, forKey: .schemaVersion)
        guard found == ContractCodec.supportedSchemaVersion else {
            throw ContractError.unsupportedSchemaVersion(
                found: found,
                supported: ContractCodec.supportedSchemaVersion
            )
        }
        payload = try Payload(from: decoder)
    }
}
