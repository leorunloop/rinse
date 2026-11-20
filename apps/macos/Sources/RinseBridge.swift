import Foundation

/// Rust C ABI 的 Swift 包装：整个 App 里唯一接触裸指针的地方。
///
/// 契约（见 `crates/rinse-ffi/include/rinse.h`）：
/// 返回的指针由 Rust 分配，必须用 `rinse_string_free` 释放，不能 `free()`。
enum RinseBridge {
    /// 本 App 编译时假定的 ABI 版本：`rinse_sample_json` 引入时升到 2。
    static let supportedABIVersion: UInt32 = 2

    /// 启动时读一次：和 `supportedABIVersion` 不一致说明链接的是旧库/旧头文件。
    static let abiVersion: UInt32 = rinse_abi_version()

    /// 读取一次带 CPU 的采样（桌面端 1 Hz 轮询用）。首次调用 `cpu` 为 `null`。
    static func sampleJSON() -> String? {
        take(rinse_sample_json(nil))
    }

    /// 读取磁盘 / 内存 / swap / FDA 状态（瞬时，`cpu` 恒为 `null`）。失败返回 `nil`（详情在 stderr）。
    static func statusJSON() -> String? {
        take(rinse_status_json(nil))
    }

    /// 执行一次扫描 + 计划，返回 `Plan` JSON。阻塞调用，必须在后台队列跑。
    static func scanJSON(_ request: ScanRequest) -> String? {
        guard let data = try? JSONEncoder().encode(request),
              let text = String(data: data, encoding: .utf8)
        else {
            return nil
        }
        return text.withCString { take(rinse_scan_json($0)) }
    }

    /// 把 Rust 交出来的堆字符串复制成 Swift String，并释放原指针。
    private static func take(_ pointer: UnsafeMutablePointer<CChar>?) -> String? {
        guard let pointer else { return nil }
        defer { rinse_string_free(pointer) }
        return String(cString: pointer)
    }
}

/// JSON → 模型。所有载荷都用 snake_case 键，统一在这里转换。
enum RinseDecode {
    private static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }

    static func status(_ json: String) throws -> StatusReport {
        try decoder().decode(StatusReport.self, from: Data(json.utf8))
    }

    static func plan(_ json: String) throws -> ScanPlan {
        try decoder().decode(ScanPlan.self, from: Data(json.utf8))
    }
}