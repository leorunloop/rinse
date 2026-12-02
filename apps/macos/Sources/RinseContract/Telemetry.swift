/// 主机硬件机型、芯片、系统版本、开机时长与平均负载。
package struct SystemInfo: Decodable, Equatable, Sendable {
    /// 硬件机型标识（如 `Mac17,2`）。
    package let model: String?
    /// 处理器 / 芯片名称（如 `Apple M5`）。
    package let chip: String?
    /// macOS 系统版本号。
    package let osVersion: String?
    /// 开机运行时长（秒）。
    package let uptimeSeconds: UInt64?
    /// 1 分钟系统平均负载。
    package let loadOne: Double?
    /// 5 分钟系统平均负载。
    package let loadFive: Double?
    /// 15 分钟系统平均负载。
    package let loadFifteen: Double?

    /// 构造主机系统摘要。
    package init(
        model: String? = nil,
        chip: String? = nil,
        osVersion: String? = nil,
        uptimeSeconds: UInt64? = nil,
        loadOne: Double? = nil,
        loadFive: Double? = nil,
        loadFifteen: Double? = nil
    ) {
        self.model = model
        self.chip = chip
        self.osVersion = osVersion
        self.uptimeSeconds = uptimeSeconds
        self.loadOne = loadOne
        self.loadFive = loadFive
        self.loadFifteen = loadFifteen
    }
}

/// 网络吞吐率与开机累计流量。
package struct NetworkStat: Decodable, Equatable, Sendable {
    /// 实时下载速率（字节/秒）；未建立窗口时为 `nil`。
    package let rxBytesPerSec: UInt64?
    /// 实时上传速率（字节/秒）；未建立窗口时为 `nil`。
    package let txBytesPerSec: UInt64?
    /// 开机以来累计接收字节。
    package let totalRxBytes: UInt64
    /// 开机以来累计发送字节。
    package let totalTxBytes: UInt64

    /// 构造网络吞吐结构。
    package init(
        rxBytesPerSec: UInt64? = nil,
        txBytesPerSec: UInt64? = nil,
        totalRxBytes: UInt64,
        totalTxBytes: UInt64
    ) {
        self.rxBytesPerSec = rxBytesPerSec
        self.txBytesPerSec = txBytesPerSec
        self.totalRxBytes = totalRxBytes
        self.totalTxBytes = totalTxBytes
    }
}

/// 磁盘底层读写吞吐率与开机累计字节。
package struct DiskIoStat: Decodable, Equatable, Sendable {
    /// 实时读取速率（字节/秒）；未建立窗口时为 `nil`。
    package let readBytesPerSec: UInt64?
    /// 实时写入速率（字节/秒）；未建立窗口时为 `nil`。
    package let writeBytesPerSec: UInt64?
    /// 开机以来累计读取字节。
    package let totalReadBytes: UInt64
    /// 开机以来累计写入字节。
    package let totalWriteBytes: UInt64

    /// 构造磁盘 I/O 结构。
    package init(
        readBytesPerSec: UInt64? = nil,
        writeBytesPerSec: UInt64? = nil,
        totalReadBytes: UInt64,
        totalWriteBytes: UInt64
    ) {
        self.readBytesPerSec = readBytesPerSec
        self.writeBytesPerSec = writeBytesPerSec
        self.totalReadBytes = totalReadBytes
        self.totalWriteBytes = totalWriteBytes
    }
}

/// 电源接入与内置电池摘要。
package struct PowerStat: Decodable, Equatable, Sendable {
    /// 是否接入交流电源。
    package let onAc: Bool
    /// 电池剩余电量百分比（0–100）；无电池桌面机为 `nil`。
    package let batteryPercent: UInt8?
    /// 是否正在充电。
    package let isCharging: Bool?
    /// 电池循环次数。
    package let cycleCount: UInt32?
    /// 电池健康度百分比（0–100）。
    package let healthPercent: UInt8?
    /// 预计剩余使用或充满分钟数。
    package let timeRemainingMinutes: UInt32?

    /// 构造电源摘要。
    package init(
        onAc: Bool,
        batteryPercent: UInt8? = nil,
        isCharging: Bool? = nil,
        cycleCount: UInt32? = nil,
        healthPercent: UInt8? = nil,
        timeRemainingMinutes: UInt32? = nil
    ) {
        self.onAc = onAc
        self.batteryPercent = batteryPercent
        self.isCharging = isCharging
        self.cycleCount = cycleCount
        self.healthPercent = healthPercent
        self.timeRemainingMinutes = timeRemainingMinutes
    }
}

/// 活跃进程资源快照。
package struct ProcessEntry: Decodable, Equatable, Sendable, Identifiable {
    /// 进程 ID。
    package let pid: Int32
    /// 进程名称。
    package let name: String
    /// 相对整机容量的 CPU 占用率（0–100）；未采样窗口时为 `nil`。
    package let cpuPercent: Double?
    /// 常驻物理内存字节数。
    package let memoryBytes: UInt64

    /// SwiftUI 列表唯一标识。
    package var id: Int32 { pid }

    /// 构造进程快照条目。
    package init(pid: Int32, name: String, cpuPercent: Double? = nil, memoryBytes: UInt64) {
        self.pid = pid
        self.name = name
        self.cpuPercent = cpuPercent
        self.memoryBytes = memoryBytes
    }
}
