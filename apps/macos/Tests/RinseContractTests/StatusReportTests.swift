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

        #expect(report.home == "/Users/alice")
        #expect(report.fullDiskAccess == .denied)
        #expect(report.memory.pressure == .normal)
        #expect(report.disk.totalBytes == 994_610_155_520)
        #expect(report.memory.swapUsedBytes == 3_725_131_776)
        #expect(
            report.cpu
                == CPUStat(userPercent: 78.8, systemPercent: 14.6, idlePercent: 6.6, nicePercent: 0, windowMs: 1000)
        )
    }

    /// 期望值取自 `ContractSamples.status` 按公式换算出来的那组数。
    @Test func derivedValuesFollowTheContractFormulas() throws {
        let report = try decode(ContractSamples.status)

        #expect(report.disk.purgeableBytes == 6_546_383_580)
        #expect(abs(report.disk.availablePercent - 61.1) < 0.05, "磁盘可用率：\(report.disk.availablePercent)")
        #expect(report.memory.usedBytes == 26_210_746_368)
        #expect(abs(report.memory.usedPercent - 76.3) < 0.05, "内存已用：\(report.memory.usedPercent)")
        let usage = try #require(report.cpu).usagePercent
        #expect(abs(usage - 93.4) < 1e-9, "CPU 使用率：\(usage)")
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
            swapTotalBytes: 0,
            swapUsedBytes: 0,
            pressure: .critical
        )
        #expect(memory.usedBytes == .max, "各项之和溢出时应停在上限")
        #expect(memory.usedPercent == 100)

        let cpu = CPUStat(userPercent: 70, systemPercent: 40, idlePercent: 0, nicePercent: 5, windowMs: 1000)
        #expect(cpu.usagePercent == 100)
    }
}
