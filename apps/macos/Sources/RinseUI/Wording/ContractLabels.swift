import RinseContract

// 契约里各个枚举在界面上的中文说法。
//
// 同一个取值在命令行与界面上是同一个词：风险与类型跟 `crates/rinse-cli/src/labels.rs` 一致，
// 档位与内存压力跟 `rinse_core::text` 一致。两边对着同一份用例核对：
// `crates/rinse-core/tests/fixtures/wording.json`。

extension Risk {
    var label: String {
        switch self {
        case .safe: return "安全"
        case .caution: return "谨慎"
        case .high: return "高风险"
        case .unknown: return "未知"
        }
    }
}

extension EntryKind {
    var label: String {
        switch self {
        case .cache: return "缓存"
        case .log: return "日志"
        case .savedState: return "窗口恢复状态"
        case .derivedData: return "Xcode 派生数据"
        case .archive: return "Xcode 归档"
        case .deviceSupport: return "真机符号缓存"
        case .trash: return "废纸篓"
        case .largeFile: return "大文件"
        case .uninstallResidue: return "卸载残留"
        case .other: return "其他"
        case .unknown: return "未知"
        }
    }
}

extension PressureLevel {
    var label: String {
        switch self {
        case .normal: return "正常"
        // 「偏高」而不是「紧张」：它是提示不是故障，也不与 critical 共用措辞。
        case .warning: return "偏高"
        case .critical: return "危急"
        case .unknown: return "未知"
        }
    }
}

extension FullDiskAccess {
    var label: String {
        switch self {
        case .granted: return "已开启"
        case .denied: return "未开启"
        case .unknown: return "未知"
        }
    }
}

extension WalkerKind {
    var label: String {
        switch self {
        case .fast: return "fast"
        case .portable: return "portable"
        case .unknown: return "未知"
        }
    }
}

extension PlanPanel {
    var label: String {
        switch self {
        case .quick: return "快洗"
        case .standard: return "标准洗"
        case .heavy: return "强力洗"
        case .delicate: return "轻柔洗"
        case .unknown: return "未知"
        }
    }
}

extension PanelChoice {
    /// 档位名（洗衣机面板语义）。
    var title: String {
        switch self {
        case .auto: return "自动"
        case .quick: return "快洗"
        case .standard: return "标准洗"
        case .heavy: return "强力洗"
        case .delicate: return "轻柔洗"
        }
    }

    /// 一句话说明这个档位清什么。
    var hint: String {
        switch self {
        case .auto: return "由规则按磁盘与内存压力选档"
        case .quick: return "只清缓存与日志，1 MB 起"
        case .standard: return "安全类型的日常垃圾"
        case .heavy: return "标准洗全部 + 满 30 天的谨慎项"
        case .delicate: return "只碰缓存与日志，最保守范围"
        }
    }
}
