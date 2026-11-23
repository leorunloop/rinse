import Foundation

/// 调用 Rust 内核失败的原因。
enum BridgeError: LocalizedError {
    /// 请求无法编码成 JSON。
    case requestEncoding(Error)
    /// C 函数返回了空指针；具体原因由 Rust 侧写到 stderr。
    case emptyResponse(function: String)
    /// 返回的 JSON 与本 App 的模型对不上。
    case responseDecoding(Error)

    var errorDescription: String? {
        switch self {
        case .requestEncoding(let error):
            return "请求编码失败：\(error.localizedDescription)"
        case .emptyResponse(let function):
            return "\(function) 没有返回结果（原因见 stderr）"
        case .responseDecoding(let error):
            return "解析返回结果失败：\(error)"
        }
    }
}

/// Rust C ABI 的 Swift 包装：整个 App 里唯一接触裸指针的地方。
///
/// 约定见 `crates/rinse-ffi/include/rinse.h`：返回的字符串由 Rust 分配，
/// 必须用 `rinse_string_free` 释放，不能 `free()`。
enum RinseBridge {
    /// 本 App 编译时假定的 ABI 版本（头文件里的 `RINSE_ABI_VERSION`）。
    static let supportedABIVersion = UInt32(RINSE_ABI_VERSION)

    /// 实际链接到的库报告的 ABI 版本；与 ``supportedABIVersion`` 不一致说明链接了别的库。
    static let linkedABIVersion: UInt32 = rinse_abi_version()

    /// 读取一次带 CPU 的系统状态；给 1 Hz 轮询用。首次调用的 `cpu` 为 `nil`。
    ///
    /// 采样状态是进程内共享的，调用方必须串行调用。
    ///
    /// - Throws: ``BridgeError``。
    static func sample() throws -> StatusReport {
        try decode(StatusReport.self, from: take(rinse_sample_json(nil), function: "rinse_sample_json"))
    }

    /// 执行一次扫描 + 裁定。
    ///
    /// 阻塞调用，可能持续数十秒，必须在后台队列执行。
    ///
    /// - Throws: ``BridgeError``。
    static func scan(_ request: ScanRequest) throws -> ScanPlan {
        let requestJSON: String
        do {
            requestJSON = String(decoding: try JSONEncoder().encode(request), as: UTF8.self)
        } catch {
            throw BridgeError.requestEncoding(error)
        }
        let responseJSON = try requestJSON.withCString {
            try take(rinse_scan_json($0), function: "rinse_scan_json")
        }
        return try decode(ScanPlan.self, from: responseJSON)
    }

    /// 把 Rust 交出来的堆字符串复制成 Swift `String`，并释放原指针。
    private static func take(_ pointer: UnsafeMutablePointer<CChar>?, function: String) throws -> String {
        guard let pointer else { throw BridgeError.emptyResponse(function: function) }
        defer { rinse_string_free(pointer) }
        return String(cString: pointer)
    }

    /// 所有载荷都用 snake_case 键，统一在这里转换。
    private static func decode<Payload: Decodable>(_ type: Payload.Type, from json: String) throws -> Payload {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        do {
            return try decoder.decode(type, from: Data(json.utf8))
        } catch {
            throw BridgeError.responseDecoding(error)
        }
    }
}
