import RinseContract

// 界面上几句要由数据拼出来的说明。放在视图之外，是为了能单独测试措辞里的判断。

extension Plan {
    /// 可回收空间下面的那行说明。
    ///
    /// 扫描不完整时可回收量只是下界：以「至少约」开头并写明原因，不让人把它当成全量。
    /// 与命令行的 `reclaimable_summary` 是同一条规则：`partial` 为真或 `unreadable_dirs > 0` 都写成「至少约」。
    var reclaimableCaption: String {
        guard isLowerBound else {
            return "入选 \(selected.count) 项 · 共 \(findings.count) 个候选项"
        }
        var parts = ["至少约", "入选 \(selected.count) 项"]
        if scan.unreadableDirs > 0 {
            parts.append("\(scan.unreadableDirs) 个目录不可读")
        }
        if scan.isPartial {
            parts.append("扫描按时限提前收尾")
        }
        return parts.joined(separator: " · ")
    }
}

extension ScanStats {
    /// 一次扫描的摘要，例如「fast · 1,051,788 文件 · 7.8 秒」。
    var caption: String {
        [
            walker.label,
            "\(DisplayFormat.groupedCount(files)) 文件",
            DisplayFormat.seconds(milliseconds: elapsedMs),
        ].joined(separator: " · ")
    }
}

extension DiskStat {
    /// 磁盘读数下面的那行说明。
    ///
    /// 可用量是「含可清除」口径；把其中可清除的部分单列，避免被当成马上能删的字节。
    var availabilityCaption: String {
        "可用率 \(DisplayFormat.percent(availablePercent)) · 其中可清除 \(DisplayFormat.byteCount(purgeableBytes))"
    }
}

extension CPUAverage {
    /// CPU 读数下面的那行说明，例如「近 3 秒 · 系统 5.1 · 用户 8.8 · 空闲 86.0」。
    var caption: String {
        [
            "近 \(coveredSeconds) 秒",
            "系统 \(DisplayFormat.oneDecimal(systemPercent))",
            "用户 \(DisplayFormat.oneDecimal(userPercent))",
            "空闲 \(DisplayFormat.oneDecimal(idlePercent))",
        ].joined(separator: " · ")
    }
}
