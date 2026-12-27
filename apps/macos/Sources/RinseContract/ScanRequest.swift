/// 扫描请求：`rinse_scan_json` 的请求体（字段见 `crates/rinse-ffi/include/rinse.h`）。
///
/// 请求里可以省略的字段都不发送，取内核的默认值：快遍历、不限时。
package struct ScanRequest: Encodable, Equatable, Sendable {
    /// 扫描根（绝对路径）：只会扫描它之内的目标。
    package let home: String
    /// 档位：指定一个，或交给内核按磁盘与内存状态选（`auto`，也是省略时的默认）。
    package let panel: PanelChoice
    /// 仅扫描指定的目标 ID 列表；为 `nil` 时遍历该档位全部目标（供单域按需补扫使用）。
    package let targetIDs: [String]?

    private enum CodingKeys: String, CodingKey {
        case home
        case panel
        case targetIDs = "targetIds"
    }

    package init(home: String, panel: PanelChoice, targetIDs: [String]? = nil) {
        self.home = home
        self.panel = panel
        self.targetIDs = targetIDs
    }
}

/// 档位怎么定：指定一个，或交给内核按磁盘与内存状态选。
///
/// 声明顺序就是界面上从左到右的排列顺序。
package enum PanelChoice: String, CaseIterable, Encodable, Sendable {
    /// 由内核的规则选档。
    case auto
    /// 快洗：只清缓存与日志。
    case quick
    /// 标准洗：安全类型的日常垃圾。
    case standard
    /// 强力洗：再加上久未变动的谨慎项。
    case heavy
    /// 轻柔洗：只碰确定安全的项。
    case delicate
}
