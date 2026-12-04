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
        Finding(
            id: id,
            path: path,
            kind: .cache,
            bytes: 5_000_000,
            risk: .safe,
            ageDays: 3,
            note: "12 个文件"
        )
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

extension ApplyReport {
    static func fixture(
        batchID: String = "batch-1796290805",
        trashedCount: UInt64 = 2,
        trashedBytes: UInt64 = 10_000_000,
        skippedCount: UInt64 = 0,
        failedCount: UInt64 = 0,
        outcomes: [ApplyOutcome] = [
            ApplyOutcome(
                findingID: "user-caches-a",
                path: "/Users/alice/Library/Caches/Google",
                status: .trashed,
                bytes: 6_000_000,
                trashedPath: "/Users/alice/.Trash/Google",
                reason: nil
            ),
            ApplyOutcome(
                findingID: "user-caches-b",
                path: "/Users/alice/Library/Caches/go-build",
                status: .trashed,
                bytes: 4_000_000,
                trashedPath: "/Users/alice/.Trash/go-build",
                reason: nil
            ),
        ]
    ) -> ApplyReport {
        ApplyReport(
            batchID: batchID,
            journalPath: "/Users/alice/Library/Application Support/Rinse/journals/\(batchID).json",
            completedAtUnix: 1_796_290_805,
            trashedCount: trashedCount,
            trashedBytes: trashedBytes,
            skippedCount: skippedCount,
            failedCount: failedCount,
            outcomes: outcomes
        )
    }
}

extension RollbackReport {
    static func fixture(
        batchID: String = "batch-1796290805",
        restoredCount: UInt64 = 2,
        skippedCount: UInt64 = 0,
        failedCount: UInt64 = 0,
        outcomes: [RollbackOutcome] = [
            RollbackOutcome(
                findingID: "user-caches-a",
                path: "/Users/alice/Library/Caches/Google",
                trashedPath: "/Users/alice/.Trash/Google",
                status: .restored,
                reason: nil
            ),
            RollbackOutcome(
                findingID: "user-caches-b",
                path: "/Users/alice/Library/Caches/go-build",
                trashedPath: "/Users/alice/.Trash/go-build",
                status: .restored,
                reason: nil
            ),
        ]
    ) -> RollbackReport {
        RollbackReport(
            batchID: batchID,
            completedAtUnix: 1_796_290_820,
            restoredCount: restoredCount,
            skippedCount: skippedCount,
            failedCount: failedCount,
            outcomes: outcomes
        )
    }
}
