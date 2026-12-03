@testable import RinseContract

// 测试用的载荷模板：各测试只改自己关心的字段，其余保持一组平常的取值。

extension StatusReport {
    static func fixture(
        generatedAtUnix: UInt64 = 1_795_165_200,
        home: String = "/Users/alice",
        cpu: CPUStat? = nil,
        availableBytes: UInt64 = 400,
        fileCacheBytes: UInt64 = 50,
        fullDiskAccess: FullDiskAccess = .granted,
        network: NetworkStat? = nil
    ) -> StatusReport {
        StatusReport(
            generatedAtUnix: generatedAtUnix,
            home: home,
            cpu: cpu,
            disk: DiskStat(totalBytes: 1000, availableBytes: availableBytes, importantAvailableBytes: 450),
            memory: MemoryStat(
                totalBytes: 800,
                appBytes: 300,
                wiredBytes: 100,
                compressedBytes: 50,
                fileCacheBytes: fileCacheBytes,
                swapTotalBytes: 200,
                swapUsedBytes: 20,
                pressure: .normal
            ),
            fullDiskAccess: fullDiskAccess,
            network: network
        )
    }
}

extension CPUStat {
    /// 一次采样；空闲由其余三态推出，四态之和恒为 100。
    static func fixture(
        user: Double,
        system: Double = 0,
        nice: Double = 0,
        windowMs: UInt64 = 1000,
        cores: UInt32 = 10
    ) -> CPUStat {
        CPUStat(
            userPercent: user,
            systemPercent: system,
            idlePercent: 100 - user - system - nice,
            nicePercent: nice,
            windowMs: windowMs,
            cores: cores
        )
    }
}

extension Finding {
    static func fixture(id: String, path: String = "/Users/alice/Library/Caches/demo") -> Finding {
        Finding(id: id, path: path, kind: .cache, bytes: 5_000_000, risk: .safe, ageDays: 3)
    }
}

extension Plan {
    static func fixture(
        panel: PlanPanel = .quick,
        generatedAtUnix: UInt64 = 1_795_159_331,
        findings: [Finding] = [],
        selectedIDs: [String] = [],
        skipped: [SkipNote] = [],
        reclaimableBytes: UInt64 = 0,
        scan: ScanStats = .fixture()
    ) -> Plan {
        Plan(
            panel: panel,
            generatedAtUnix: generatedAtUnix,
            findings: findings,
            selected: selectedIDs.map { SelectedItem(findingID: $0) },
            skipped: skipped,
            reclaimableBytes: reclaimableBytes,
            dispatch: DispatchTrace(reasons: ["用户指定档位"]),
            scan: scan
        )
    }
}

extension ScanStats {
    static func fixture(
        files: UInt64 = 12,
        elapsedMs: UInt64 = 9,
        walker: WalkerKind = .fast,
        isPartial: Bool = false,
        unreadableDirs: UInt64 = 0
    ) -> ScanStats {
        ScanStats(
            files: files,
            elapsedMs: elapsedMs,
            walker: walker,
            isPartial: isPartial,
            unreadableDirs: unreadableDirs
        )
    }
}
