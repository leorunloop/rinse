import Foundation

// 契约里的枚举，以及各自在界面上的中文标签。
//
// 解码规则：出现尚未认识的取值时落到各自的 `unknown`，而不是让整份载荷解码失败——
// Rust 侧新增一个取值不该让旧界面整屏报错。

/// 取值集合开放的契约枚举：不认识的原始值解码成 `unknown`。
protocol LenientDecodable: Decodable, RawRepresentable where RawValue == String {
    static var unknown: Self { get }
}

extension LenientDecodable {
    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = Self(rawValue: raw) ?? Self.unknown
    }
}

/// 内存压力等级。只做标签映射，不使用任何自算公式。
enum PressureLevel: String, LenientDecodable {
    case normal
    case warning
    case critical
    case unknown

    var label: String {
        switch self {
        case .normal: return "正常"
        // warning 用「偏高」而不是「紧张」：它是提示不是故障，也不与 critical 共用措辞。
        case .warning: return "偏高"
        case .critical: return "危急"
        case .unknown: return "未知"
        }
    }
}

/// 完全磁盘访问状态。
enum FullDiskAccess: String, LenientDecodable {
    case granted
    case denied
    case unknown
}

/// 风险等级。
enum Risk: String, LenientDecodable {
    case safe
    case caution
    case high
    case unknown

    var label: String {
        switch self {
        case .safe: return "安全"
        case .caution: return "谨慎"
        case .high: return "高危"
        case .unknown: return "未知"
        }
    }
}

/// 候选项属于哪类垃圾。
enum EntryKind: String, LenientDecodable {
    case cache
    case log
    case savedState = "saved_state"
    case derivedData = "derived_data"
    case archive
    case deviceSupport = "device_support"
    case trash
    case largeFile = "large_file"
    case uninstallResidue = "uninstall_residue"
    case other
    case unknown

    var label: String {
        switch self {
        case .cache: return "缓存"
        case .log: return "日志"
        case .savedState: return "窗口状态"
        case .derivedData: return "构建缓存"
        case .archive: return "归档"
        case .deviceSupport: return "设备支持"
        case .trash: return "废纸篓"
        case .largeFile: return "大文件"
        case .uninstallResidue: return "卸载残留"
        case .other, .unknown: return "其他"
        }
    }
}

/// 面板选择；原始值就是请求 JSON 里 `panel` 的取值。
enum RinsePanel: String, CaseIterable, Identifiable, Encodable {
    case auto
    case quick
    case standard
    case heavy
    case delicate

    var id: String { rawValue }

    var title: String {
        switch self {
        case .auto: return "自动"
        case .quick: return "快洗"
        case .standard: return "标准洗"
        case .heavy: return "强力洗"
        case .delicate: return "轻柔洗"
        }
    }

    var hint: String {
        switch self {
        case .auto: return "由规则按磁盘与内存压力选档"
        case .quick: return "只清缓存与日志，1 MiB 起"
        case .standard: return "安全类型的日常垃圾"
        case .heavy: return "标准洗全部 + 满 30 天的谨慎项"
        case .delicate: return "只碰缓存与日志，逐项确认（M2）"
        }
    }
}
