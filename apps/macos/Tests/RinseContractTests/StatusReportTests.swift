import Foundation
import Testing

@testable import RinseContract

/// `status` 载荷的解码，以及不在 JSON 里、由界面按契约公式算出来的量。
@Suite struct StatusReportTests {
    private func decode(_ json: String) throws -> StatusReport {
        try ContractCodec.decode(StatusReport.self, from: Data(json.utf8))
    }

    @Test func documentedSampleDecodes() throws {
        let report = try decode(ContractSamples.status)

        #expect(report.generatedAtUnix == 1_795_165_200)
        #expect(report.home == "/Users/alice")
        #expect(report.fullDiskAccess == .denied)
        #expect(report.memory.pressure == .normal)
        #expect(report.memory.fileCacheBytes == 6_509_772_800)
        #expect(report.disk.totalBytes == 994_610_155_520)
        #expect(report.memory.swapUsedBytes == 3_725_131_776)
        #expect(
            report.cpu
                == CPUStat(
                    userPercent: 78.8,
                    systemPercent: 14.6,
                    idlePercent: 6.6,
                    nicePercent: 0,
                    windowMs: 1000,
                    cores: 10
                )
        )
    }

    /// 期望值取自 `ContractSamples.status` 按公式换算出来的那组数。
    @Test func derivedValuesFollowTheContractFormulas() throws {
        let report = try decode(ContractSamples.status)

        #expect(report.disk.purgeableBytes == 6_546_383_580)
        #expect(report.disk.usedBytes == 386_841_005_348)
        #expect(abs(report.disk.availablePercent - 61.1) < 0.05, "磁盘可用率：\(report.disk.availablePercent)")
        #expect(report.memory.usedBytes == 26_210_746_368)
        #expect(abs(report.memory.usedPercent - 76.3) < 0.05, "内存已用：\(report.memory.usedPercent)")
        let usage = try #require(report.cpu).usagePercent
        #expect(abs(usage - 93.4) < 1e-9, "CPU 使用率：\(usage)")
    }

    @Test func fileCacheBytesDoesNotCountTowardUsedBytes() {
        let memory = MemoryStat(
            totalBytes: 1_000,
            appBytes: 300,
            wiredBytes: 100,
            compressedBytes: 50,
            fileCacheBytes: 400,
            swapTotalBytes: 0,
            swapUsedBytes: 0,
            pressure: .normal
        )

        #expect(memory.usedBytes == 450, "文件缓存可随时回收，不计入已用内存")
        #expect(abs(memory.usedPercent - 45.0) < 1e-9)
    }

    @Test func nullCPUDecodesAsNoSampleRatherThanZero() throws {
        let json = ContractSamples.status.replacingOccurrences(
            of: #""cpu": \{[^}]*\}"#,
            with: #""cpu": null"#,
            options: .regularExpression
        )

        #expect(try decode(json).cpu == nil)
    }

    @Test func unrecognizedEnumValuesDecodeAsUnknown() throws {
        let json = ContractSamples.status
            .replacingOccurrences(of: #""pressure": "normal""#, with: #""pressure": "extreme""#)
            .replacingOccurrences(of: #""full_disk_access": "denied""#, with: #""full_disk_access": "partial""#)

        let report = try decode(json)

        #expect(report.memory.pressure == .unknown)
        #expect(report.fullDiskAccess == .unknown)
    }

    @Test(arguments: [
        ("normal", PressureLevel.normal),
        ("warning", PressureLevel.warning),
        ("critical", PressureLevel.critical),
        ("unknown", PressureLevel.unknown),
    ])
    func everyDocumentedPressureLevelDecodes(wireName: String, expected: PressureLevel) throws {
        let json = ContractSamples.status.replacingOccurrences(
            of: #""pressure": "normal""#,
            with: #""pressure": "\#(wireName)""#
        )

        #expect(try decode(json).memory.pressure == expected)
    }

    @Test(arguments: [
        ("granted", FullDiskAccess.granted),
        ("denied", FullDiskAccess.denied),
        ("unknown", FullDiskAccess.unknown),
    ])
    func everyDocumentedFullDiskAccessStateDecodes(wireName: String, expected: FullDiskAccess) throws {
        let json = ContractSamples.status.replacingOccurrences(
            of: #""full_disk_access": "denied""#,
            with: #""full_disk_access": "\#(wireName)""#
        )

        #expect(try decode(json).fullDiskAccess == expected)
    }

    @Test func percentagesAreZeroWhenTheTotalIsUnknown() {
        let disk = DiskStat(totalBytes: 0, availableBytes: 0, importantAvailableBytes: 0)
        let memory = MemoryStat(
            totalBytes: 0,
            appBytes: 0,
            wiredBytes: 0,
            compressedBytes: 0,
            fileCacheBytes: 0,
            swapTotalBytes: 0,
            swapUsedBytes: 0,
            pressure: .unknown
        )

        // 分母为 0 时是 0，不是 NaN。
        #expect(disk.availablePercent == 0)
        #expect(memory.usedPercent == 0)
    }

    @Test func outOfRangeReadingsAreClampedInsteadOfTrapping() {
        let disk = DiskStat(totalBytes: 100, availableBytes: 40, importantAvailableBytes: 400)
        #expect(disk.availablePercent == 100)

        // 含可清除的可用量比真实可写还小：可清除按 0 算，不能下溢。
        let inverted = DiskStat(totalBytes: 100, availableBytes: 40, importantAvailableBytes: 30)
        #expect(inverted.purgeableBytes == 0)

        let memory = MemoryStat(
            totalBytes: 8,
            appBytes: .max,
            wiredBytes: .max,
            compressedBytes: 3,
            fileCacheBytes: 0,
            swapTotalBytes: 0,
            swapUsedBytes: 0,
            pressure: .critical
        )
        #expect(memory.usedBytes == .max, "各项之和溢出时应停在上限")
        #expect(memory.usedPercent == 100)

        let cpu = CPUStat(userPercent: 70, systemPercent: 40, idlePercent: 0, nicePercent: 5, windowMs: 1000, cores: 0)
        #expect(cpu.usagePercent == 100)
    }

    @Test func extendedTelemetryFieldsDecodeWhenPresent() throws {
        let json = """
            {
              "schema_version": 2,
              "generated_at_unix": 1795165200,
              "home": "/Users/alice",
              "cpu": null,
              "disk": {
                "total_bytes": 1000,
                "available_bytes": 400,
                "important_available_bytes": 450,
                "volume": "/"
              },
              "memory": {
                "total_bytes": 800,
                "app_bytes": 300,
                "wired_bytes": 100,
                "compressed_bytes": 50,
                "file_cache_bytes": 50,
                "swap_total_bytes": 200,
                "swap_used_bytes": 20,
                "pressure": "normal"
              },
              "full_disk_access": "granted",
              "system": {
                "model": "Mac17,2",
                "chip": "Apple M5",
                "os_version": "27.2.1",
                "uptime_seconds": 72292,
                "load_one": 2.5,
                "load_five": 2.1,
                "load_fifteen": 1.8
              },
              "cpu_cores_percent": [12.0, 24.5],
              "network": {
                "rx_bytes_per_sec": 1500000,
                "tx_bytes_per_sec": 240000,
                "total_rx_bytes": 90000000,
                "total_tx_bytes": 12000000
              },
              "disk_io": {
                "read_bytes_per_sec": 8000000,
                "write_bytes_per_sec": 1200000,
                "total_read_bytes": 500000000,
                "total_write_bytes": 200000000
              },
              "power": {
                "on_ac": true,
                "battery_percent": 80,
                "is_charging": false,
                "cycle_count": 42,
                "health_percent": 98
              },
              "top_cpu_processes": [
                { "pid": 101, "name": "WindowServer", "cpu_percent": 14.2, "memory_bytes": 1024000 }
              ],
              "top_memory_processes": [
                { "pid": 202, "name": "Xcode", "cpu_percent": 3.1, "memory_bytes": 4096000 }
              ]
            }
            """
        let report = try decode(json)
        #expect(report.system?.chip == "Apple M5")
        #expect(report.system?.uptimeSeconds == 72_292)
        #expect(report.cpuCoresPercent == [12.0, 24.5])
        #expect(report.network?.rxBytesPerSec == 1_500_000)
        #expect(report.diskIo?.writeBytesPerSec == 1_200_000)
        #expect(report.power?.batteryPercent == 80)
        #expect(report.topCpuProcesses?.first?.name == "WindowServer")
        #expect(report.topMemoryProcesses?.first?.name == "Xcode")
    }
}
