@testable import RinseContract

/// 内存释放测试用的载荷模板。
enum MemoryDrainFixtures {
    static let mb: UInt64 = 1024 * 1024

    static func memory(
        total: UInt64 = 32_000 * mb,
        app: UInt64 = 8_000 * mb,
        compressed: UInt64 = 4_000 * mb,
        fileCache: UInt64 = 3_000 * mb,
        pressure: PressureLevel = .normal
    ) -> MemoryStat {
        MemoryStat(
            totalBytes: total,
            appBytes: app,
            wiredBytes: 2_000 * mb,
            compressedBytes: compressed,
            fileCacheBytes: fileCache,
            swapTotalBytes: 0,
            swapUsedBytes: 0,
            pressure: pressure
        )
    }

    static func group(
        id: String,
        name: String,
        pid: Int32,
        footprintMB: UInt64,
        kind: ProcessGroupKind = .appBundle,
        cpu: Double = 0,
        diskIo: Bool = false,
        protected: Bool = false,
        children: [ProcessChildEntry] = []
    ) -> MemoryProcessGroup {
        MemoryProcessGroup(
            id: id,
            kind: kind,
            name: name,
            bundleID: kind == .appBundle ? "com.example.\(name)" : nil,
            bundlePath: kind == .appBundle ? "/Applications/\(name).app" : nil,
            primaryPID: pid,
            pids: [pid],
            processCount: 1,
            footprintBytes: footprintMB * mb,
            footprintExact: true,
            cpuPercent: cpu,
            diskIoActive: diskIo,
            protected: protected,
            protectedReason: protected ? "系统关键进程，不可退出" : nil,
            growth: nil,
            children: children
        )
    }

    static func child(
        pid: Int32,
        name: String,
        footprintMB: UInt64,
        resettable: Bool = true
    ) -> ProcessChildEntry {
        ProcessChildEntry(
            pid: pid,
            name: name,
            footprintBytes: footprintMB * mb,
            resettableSubprocess: resettable
        )
    }

    static func report(
        memory: MemoryStat = memory(),
        groups: [MemoryProcessGroup]
    ) -> MemoryDrainSnapshotReport {
        MemoryDrainSnapshotReport(
            schemaVersion: 2,
            generatedAtUnix: 1_796_802_000,
            memory: memory,
            groups: groups,
            advice: MemoryDrainAdvice(
                policy: "heuristic",
                headline: "测试快照",
                recommendedGroupIDs: groups.filter { !$0.protected }.map(\.id),
                notes: ["文件缓存不计入已用内存。"]
            )
        )
    }

    static func status(memory: MemoryStat) -> StatusReport {
        StatusReport(
            generatedAtUnix: 1_796_802_001,
            home: "/Users/alice",
            cpu: nil,
            disk: DiskStat(totalBytes: 1_000, availableBytes: 500, importantAvailableBytes: 600),
            memory: memory,
            fullDiskAccess: .granted
        )
    }

    static let standardGroups: [MemoryProcessGroup] = [
        group(
            id: "app:recommended",
            name: "Recommended",
            pid: 100,
            footprintMB: 500,
            children: [
                child(pid: 101, name: "Renderer", footprintMB: 250),
                child(pid: 102, name: "CacheWorker", footprintMB: 50, resettable: false),
            ]
        ),
        group(id: "app:window", name: "Windowed", pid: 200, footprintMB: 400),
        group(id: "app:front", name: "Frontmost", pid: 300, footprintMB: 350),
        group(id: "app:cpu", name: "CPUBusy", pid: 400, footprintMB: 300, cpu: 12),
        group(id: "app:io", name: "IOBusy", pid: 500, footprintMB: 250, diskIo: true),
        group(
            id: "sys:WindowServer",
            name: "WindowServer",
            pid: 178,
            footprintMB: 900,
            kind: .systemProtected,
            protected: true,
            children: [child(pid: 179, name: "ProtectedHelper", footprintMB: 700)]
        ),
        group(
            id: "proc:gopls",
            name: "gopls",
            pid: 700,
            footprintMB: 800,
            kind: .standaloneProcess
        ),
        group(
            id: "proc:small",
            name: "Small",
            pid: 800,
            footprintMB: 100,
            kind: .standaloneProcess
        ),
    ]

    static let standardOccupancy: [Int32: RunningAppOccupancy] = [
        100: RunningAppOccupancy(
            pid: 100,
            bundleID: "com.example.Recommended",
            isRegularApp: true,
            isActiveFrontmost: false,
            isHidden: false,
            hasVisibleWindow: false
        ),
        200: RunningAppOccupancy(
            pid: 200,
            bundleID: "com.example.Windowed",
            isRegularApp: true,
            isActiveFrontmost: false,
            isHidden: false,
            hasVisibleWindow: true
        ),
        300: RunningAppOccupancy(
            pid: 300,
            bundleID: "com.example.Frontmost",
            isRegularApp: true,
            isActiveFrontmost: true,
            isHidden: false,
            hasVisibleWindow: true
        ),
        400: RunningAppOccupancy(
            pid: 400,
            bundleID: "com.example.CPUBusy",
            isRegularApp: true,
            isActiveFrontmost: false,
            isHidden: false,
            hasVisibleWindow: true
        ),
        500: RunningAppOccupancy(
            pid: 500,
            bundleID: "com.example.IOBusy",
            isRegularApp: true,
            isActiveFrontmost: false,
            isHidden: false,
            hasVisibleWindow: true
        ),
    ]
}
