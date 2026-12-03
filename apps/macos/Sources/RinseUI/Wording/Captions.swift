import Foundation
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

    /// 首页轴外可回收行中数值后面的补充说明（避免重复「至少约」前缀）。
    var reclaimableTailCaption: String {
        guard isLowerBound else {
            return "入选 \(DisplayFormat.groupedCount(UInt64(selected.count))) 项"
        }
        var parts = ["入选 \(DisplayFormat.groupedCount(UInt64(selected.count))) 项"]
        if scan.unreadableDirs > 0 {
            parts.append("\(DisplayFormat.groupedCount(scan.unreadableDirs)) 个目录不可读")
        }
        if scan.isPartial {
            parts.append("扫描按时限提前收尾")
        }
        return parts.joined(separator: " · ")
    }

    /// 上次扫描统计第一行：`HH:mm:ss · 档位 · walker · 文件数 · 耗时`。
    func scanSummaryCaption(timeZone: TimeZone = .current) -> String {
        [
            DisplayFormat.clockTime(unixSeconds: generatedAtUnix, timeZone: timeZone),
            panel.label,
            scan.caption,
        ].joined(separator: " · ")
    }

    /// 上次扫描统计第二行：候选、入选、跳过，以及不可读或超时截断提示。
    var scanDetailCaption: String {
        var parts = [
            "\(DisplayFormat.groupedCount(UInt64(findings.count))) 个候选",
            "入选 \(DisplayFormat.groupedCount(UInt64(selected.count)))",
            "跳过 \(DisplayFormat.groupedCount(UInt64(skipped.count)))",
        ]
        if scan.unreadableDirs > 0 {
            parts.append("\(DisplayFormat.groupedCount(scan.unreadableDirs)) 个目录不可读")
        }
        if scan.isPartial {
            parts.append("扫描按时限提前收尾")
        }
        return parts.joined(separator: " · ")
    }

    /// 紧凑底卡使用的单行扫描统计：`HH:mm:ss · 档位 · 文件数 · 耗时 · 候选/入选`。
    func compactScanSummaryCaption(timeZone: TimeZone = .current) -> String {
        let candidateCount = DisplayFormat.groupedCount(UInt64(findings.count))
        let selectedCount = DisplayFormat.groupedCount(UInt64(selected.count))
        var parts = [
            DisplayFormat.clockTime(unixSeconds: generatedAtUnix, timeZone: timeZone),
            panel.label,
            "\(DisplayFormat.groupedCount(scan.files)) 文件",
            DisplayFormat.seconds(milliseconds: scan.elapsedMs),
            "\(candidateCount) 候选 / 入选 \(selectedCount)",
        ]
        if scan.unreadableDirs > 0 {
            parts.append("\(DisplayFormat.groupedCount(scan.unreadableDirs)) 个目录不可读")
        }
        if scan.isPartial {
            parts.append("按时限提前收尾")
        }
        return parts.joined(separator: " · ")
    }

    /// 扫描结果页眉题与数量口径之间的中点分隔符。
    ///
    /// 中点不带在句子里、由布局在它两侧各给一个同样的间距：写成 `"· 建议清理…"` 的话，
    /// 中点左边是布局间距、右边是「布局间距 + 空格宽度」，看上去永远偏左。
    static let resultsMetaSeparator = "·"

    /// 扫描结果页左上眉题：紧跟大数字之后并共享左轴，一句话交代数字代表的清理对象。
    ///
    /// 体积、单位、眉题、数量在同一个基线上连读（`67.5 GB 可释放 · 建议清理 91 / 206 项`），
    /// 所以眉题不再重复主语式长句，只留动词短语。
    var resultsHeroTitle: String {
        if selected.isEmpty {
            if findings.isEmpty {
                return isLowerBound ? "可读范围内未发现可清理项" : "当前未发现可清理项"
            }
            return isLowerBound ? "可读范围内暂无建议清理项" : "当前暂无建议清理项"
        }
        return isLowerBound ? "至少可释放" : "可释放"
    }

    /// 扫描结果页眉题旁的数量口径（与左眉题共排，交代建议清理占比）。
    ///
    /// 不含中点：分隔符见 ``resultsMetaSeparator``，由视图统一给出两侧间距。
    var resultsScopeBadge: String? {
        guard !findings.isEmpty else { return nil }
        let totalCount = DisplayFormat.groupedCount(UInt64(findings.count))
        guard !selected.isEmpty else {
            return "共发现 \(totalCount) 项"
        }
        let selectedCount = DisplayFormat.groupedCount(UInt64(selected.count))
        if selected.count < findings.count {
            return "建议清理 \(selectedCount) / \(totalCount) 项"
        }
        return "建议清理 \(selectedCount) 项"
    }

    /// 扫描结果页右上角紧贴「重新扫描」的紧凑遍历遥测与受限目录提示。
    var resultsMetaCaption: String {
        var parts = [
            "\(DisplayFormat.groupedCount(scan.files)) 文件",
            DisplayFormat.seconds(milliseconds: scan.elapsedMs),
        ]
        if scan.unreadableDirs > 0 {
            parts.append("\(DisplayFormat.groupedCount(scan.unreadableDirs)) 目录未计入")
        }
        if scan.isPartial {
            parts.append("按时限收尾")
        }
        return parts.joined(separator: " · ")
    }

    /// 扫描结果页摘要悬停说明：解释体积口径与受限目录引起的下界提示。
    var resultsSummaryHelp: String {
        let base = "以上体积为当前建议清理项（缓存、日志等冗余占用）的去重合计大小。"
        guard isLowerBound else {
            return base
        }
        return "\(base) 部分目录受权限限制或提前收尾未计入，实际可释放空间至少为此数值。"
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

    /// 首页水位表副行摘要：`总容量 · 已用 · 可用率`。
    var summaryCaption: String {
        [
            "\(DisplayFormat.byteCount(totalBytes)) 总量",
            "已用 \(DisplayFormat.byteCount(usedBytes))",
            "\(DisplayFormat.percent(availablePercent)) 可用",
        ].joined(separator: " · ")
    }
}

extension MemoryStat {
    /// 内存压力标签，例如「压力：正常」。
    var pressureCaption: String {
        "压力：\(pressure.label)"
    }

    /// 内存四分解明细：`App · 联动 · 压缩 · 缓存（可回收）`。
    var breakdownCaption: String {
        [
            "App \(DisplayFormat.byteCount(appBytes))",
            "联动 \(DisplayFormat.byteCount(wiredBytes))",
            "压缩 \(DisplayFormat.byteCount(compressedBytes))",
            "缓存 \(DisplayFormat.byteCount(fileCacheBytes))（可回收）",
        ].joined(separator: " · ")
    }
}

extension CPUAverage {
    /// CPU 读数下面的那行说明；`cores > 0` 时附上逻辑核数。
    var caption: String {
        caption(cores: cores)
    }

    /// 指定逻辑核数的 CPU 明细拼装；`cores == 0` 时省略核数。
    func caption(cores: UInt32) -> String {
        var parts = [
            "近 \(coveredSeconds) 秒",
            "系统 \(DisplayFormat.oneDecimal(systemPercent))",
            "用户 \(DisplayFormat.oneDecimal(userPercent))",
            "空闲 \(DisplayFormat.oneDecimal(idlePercent))",
        ]
        if cores > 0 {
            parts.append("\(cores) 核")
        }
        return parts.joined(separator: " · ")
    }
}

extension SystemInfo {
    /// CPU 卡片右上角平均负载说明；任一负载缺失时返回 `nil`。
    var loadCaption: String? {
        guard let loadOne, let loadFive, let loadFifteen else {
            return nil
        }
        let l1 = DisplayFormat.oneDecimal(loadOne)
        let l5 = DisplayFormat.oneDecimal(loadFive)
        let l15 = DisplayFormat.oneDecimal(loadFifteen)
        return "负载 \(l1) / \(l5) / \(l15)"
    }

    /// 窗口底部硬件规格铭牌（处理器 · 机型 · macOS 版本）；全空时返回 `unavailable`。
    var hardwareSummaryCaption: String {
        let osText = osVersion.flatMap { $0.isEmpty ? nil : "macOS \($0)" }
        let parts = [chip, model, osText]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
        return parts.isEmpty ? DisplayFormat.unavailable : parts.joined(separator: " · ")
    }

    /// 窗口底部已运行时长说明（如 `已运行 1 天 15 时`）。
    var uptimeCaption: String {
        guard let uptimeSeconds else {
            return "已运行 \(DisplayFormat.unavailable)"
        }
        return "已运行 \(DisplayFormat.uptime(uptimeSeconds))"
    }
}

extension PowerStat {
    /// 电源行单行摘要（区分有/无电池、充电中、交流供电与使用电池）。
    var summaryCaption: String {
        guard let percent = batteryPercent else {
            return onAc ? "交流供电" : "电池"
        }
        if isCharging == true {
            return "电池 \(percent)% · 充电中"
        }
        return onAc ? "电池 \(percent)% · 交流供电" : "电池 \(percent)% · 使用电池"
    }

    /// 电源行悬停详情（摘要 + 健康度 + 循环次数 + 预计分钟数）。
    var detailTooltip: String {
        var details = [summaryCaption]
        if let health = healthPercent {
            details.append("健康度 \(health)%")
        }
        if let cycles = cycleCount {
            details.append("循环 \(cycles) 次")
        }
        if let mins = timeRemainingMinutes {
            details.append("约 \(mins) 分钟")
        }
        return details.joined(separator: " · ")
    }
}

extension NetworkStat {
    /// 网络接口开机累计收发流量悬停提示。
    var totalsTooltip: String {
        let rx = DisplayFormat.byteCount(totalRxBytes)
        let tx = DisplayFormat.byteCount(totalTxBytes)
        return "开机累计接收 \(rx) · 发送 \(tx)"
    }
}

extension DiskIoStat {
    /// 磁盘驱动器开机累计读写流量悬停提示。
    var totalsTooltip: String {
        let read = DisplayFormat.byteCount(totalReadBytes)
        let write = DisplayFormat.byteCount(totalWriteBytes)
        return "开机累计读取 \(read) · 写入 \(write)"
    }
}
