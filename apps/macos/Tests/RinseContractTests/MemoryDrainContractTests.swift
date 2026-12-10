import Foundation
import Testing

@testable import RinseContract

/// ABI 5 内存诊断快照的完整解码。
@Suite struct MemoryDrainContractTests {
    private let json = """
        {
          "schema_version": 2,
          "generated_at_unix": 1796802000,
          "memory": {
            "total_bytes": 34359738368,
            "app_bytes": 11900000000,
            "wired_bytes": 3800000000,
            "compressed_bytes": 10800000000,
            "file_cache_bytes": 4900000000,
            "swap_total_bytes": 0,
            "swap_used_bytes": 0,
            "pressure": "warning"
          },
          "groups": [
            {
              "id": "app:com.example.dsh-desktop",
              "kind": "app_bundle",
              "name": "DSH Desktop",
              "bundle_id": "com.example.dsh-desktop",
              "bundle_path": "/Applications/DSH Desktop.app",
              "primary_pid": 4120,
              "pids": [4120, 4128, 4135],
              "process_count": 3,
              "footprint_bytes": 2980000000,
              "footprint_exact": true,
              "cpu_percent": 2.1,
              "disk_io_active": false,
              "protected": false,
              "protected_reason": null,
              "growth": {
                "window_minutes": 30,
                "delta_bytes": 840000000,
                "is_leaking_suspected": true
              },
              "children": [
                {
                  "pid": 4128,
                  "name": "DSH Desktop Helper (Renderer)",
                  "footprint_bytes": 2310000000,
                  "resettable_subprocess": true
                }
              ]
            },
            {
              "id": "sys:WindowServer",
              "kind": "system_protected",
              "name": "WindowServer",
              "bundle_id": null,
              "bundle_path": null,
              "primary_pid": 178,
              "pids": [178],
              "process_count": 1,
              "footprint_bytes": 1420000000,
              "footprint_exact": false,
              "cpu_percent": 3.4,
              "disk_io_active": false,
              "protected": true,
              "protected_reason": "系统图形合成器，不可直接关闭",
              "growth": null,
              "children": []
            }
          ],
          "advice": {
            "policy": "heuristic",
            "headline": "内存压力偏高，建议先退出无窗口后台应用。",
            "recommended_group_ids": ["app:com.example.dsh-desktop"],
            "notes": ["文件缓存不计入已用内存。"]
          }
        }
        """

    @Test func decodesTheFullMemoryDrainContract() throws {
        let data = Data(json.utf8)
        let report = try ContractCodec.decode(MemoryDrainSnapshotReport.self, from: data)

        #expect(report.schemaVersion == 2)
        #expect(report.generatedAtUnix == 1_796_802_000)
        #expect(report.memory.pressure == .warning)
        #expect(report.groups.count == 2)

        let app = try #require(report.groups.first)
        #expect(app.id == "app:com.example.dsh-desktop")
        #expect(app.kind == .appBundle)
        #expect(app.bundleID == "com.example.dsh-desktop")
        #expect(app.primaryPID == 4120)
        #expect(app.pids == [4120, 4128, 4135])
        #expect(app.processCount == 3)
        #expect(app.diskIoActive == false)
        #expect(app.protected == false)
        #expect(app.growth?.windowMinutes == 30)
        #expect(app.growth?.deltaBytes == 840_000_000)
        #expect(app.growth?.isLeakingSuspected == true)
        #expect(app.children.count == 1)
        #expect(app.children[0].pid == 4128)
        #expect(app.children[0].resettableSubprocess == true)

        let protected = try #require(report.groups.last)
        #expect(protected.kind == .systemProtected)
        #expect(protected.protected == true)
        #expect(protected.protectedReason == "系统图形合成器，不可直接关闭")
        #expect(protected.growth == nil)

        #expect(report.advice.policy == "heuristic")
        #expect(report.advice.recommendedGroupIDs == ["app:com.example.dsh-desktop"])
        #expect(report.advice.notes.count == 1)
    }

    @Test func rejectsAnUnknownSchemaVersion() {
        let unknown = json.replacingOccurrences(of: "\"schema_version\": 2", with: "\"schema_version\": 99")
        #expect(throws: ContractError.self) {
            try ContractCodec.decode(MemoryDrainSnapshotReport.self, from: Data(unknown.utf8))
        }
    }
}
