import Foundation
import Testing

@testable import RinseContract

/// ABI 6 空间只读契约的 snake_case 解码与请求编码。
@Suite struct SpaceContractTests {
    @Test func decodesStartResponseWithSnakeCaseKeys() throws {
        let json = """
            {"session_id":"space-42","status":"scanning"}
            """
        let response = try ContractCodec.decodeUnversioned(
            SpaceScanStartResponse.self,
            from: Data(json.utf8)
        )
        #expect(response.sessionID == "space-42")
        #expect(response.status == .scanning)
    }

    @Test func decodesChildrenPageWithSnakeCaseKeys() throws {
        let json = """
            {
              "node_id": 7,
              "breadcrumbs": [{"id": 7, "name": "Downloads", "path": "/Users/a/Downloads"}],
              "total_alloc_bytes": 4096,
              "total_count": 1,
              "entries": [{
                "id": 9,
                "parent_id": 7,
                "name": "archive.dmg",
                "path": "/Users/a/Downloads/archive.dmg",
                "kind": "file",
                "tags": 2,
                "alloc_bytes": 4096,
                "logical_bytes": 4096,
                "item_count": 1,
                "modified_unix": 1796802000,
                "share_ratio": 1.0,
                "protected": false,
                "protected_reason": null,
                "guide": null
              }]
            }
            """
        let page = try ContractCodec.decodeUnversioned(
            SpaceChildrenPage.self,
            from: Data(json.utf8)
        )
        #expect(page.nodeID == 7)
        #expect(page.totalAllocBytes == 4096)
        #expect(page.entries.first?.parentID == 7)
        #expect(page.entries.first?.tags.contains(.installerArchive) == true)
    }

    @Test func encodesSpaceSessionRequestAsSnakeCase() throws {
        let request = SpaceSessionRequest(sessionID: "space-42")
        let data = try ContractCodec.encode(request)
        let text = String(decoding: data, as: UTF8.self)
        #expect(text == #"{"session_id":"space-42"}"#)
    }

    @Test func decodesApplyReportWithPrunedCountAndVolume() throws {
        let json = """
            {
              "apply": {
                "schema_version": 2,
                "batch_id": "batch-space-1",
                "journal_path": "/Users/a/Library/Application Support/Rinse/journals/batch-space-1.json",
                "completed_at_unix": 1796802000,
                "trashed_count": 1,
                "trashed_bytes": 4096,
                "skipped_count": 0,
                "failed_count": 0,
                "outcomes": []
              },
              "pruned_count": 1,
              "root_alloc_bytes": 8192,
              "volume": {
                "total_bytes": 100000,
                "scanned_bytes": 8192,
                "purgeable_bytes": 0,
                "available_bytes": 50000,
                "unscanned_or_protected_bytes": 91808,
                "inaccessible_dir_count": 0
              }
            }
            """
        let report = try ContractCodec.decodeUnversioned(
            SpaceApplyReport.self,
            from: Data(json.utf8)
        )
        #expect(report.apply.trashedCount == 1)
        #expect(report.prunedCount == 1)
        #expect(report.rootAllocBytes == 8192)
        #expect(report.volume?.scannedBytes == 8192)
    }

    @Test func decodesSnapshotReportWithKindAndReferenceCommand() throws {
        let json = """
            {
              "mount_point": "/System/Volumes/Data",
              "apfs_supported": true,
              "snapshots": [{
                "name": "com.apple.TimeMachine.2026-12-13-120000.local",
                "uuid": "SNAPSHOT-UUID",
                "xid": 42,
                "created_unix": 1797163200,
                "purgeable": true,
                "kind": "time_machine",
                "kind_label": "Time Machine",
                "reference_command": "tmutil deletelocalsnapshots 2026-12-13-120000"
              }],
              "note": null
            }
            """
        let report = try ContractCodec.decodeUnversioned(
            SpaceSnapshotReport.self,
            from: Data(json.utf8)
        )
        #expect(report.apfsSupported)
        #expect(report.snapshots.first?.kind == .timeMachine)
        #expect(report.snapshots.first?.createdUnix == 1_797_163_200)
        #expect(report.snapshots.first?.referenceCommand?.hasPrefix("tmutil") == true)
    }

    @Test func decodesInsightReportWithNotes() throws {
        let json = """
            {
              "policy": "heuristic",
              "headline": "Downloads 是当前最大占用",
              "notes": ["按顶层目录体积排序。", "APFS Clone 不重复计入。"]
            }
            """
        let report = try ContractCodec.decodeUnversioned(
            SpaceInsightReport.self,
            from: Data(json.utf8)
        )
        #expect(report.policy == "heuristic")
        #expect(report.headline.contains("Downloads"))
        #expect(report.notes.count == 2)
    }

    @Test func unknownSnapshotKindDecodesLeniently() throws {
        let json = """
            {
              "mount_point": "/",
              "apfs_supported": true,
              "snapshots": [{
                "name": "future.snapshot",
                "uuid": "FUTURE-UUID",
                "xid": 7,
                "created_unix": null,
                "purgeable": false,
                "kind": "future_kind",
                "kind_label": "未来快照",
                "reference_command": null
              }],
              "note": null
            }
            """
        let report = try ContractCodec.decodeUnversioned(
            SpaceSnapshotReport.self,
            from: Data(json.utf8)
        )
        #expect(report.snapshots.first?.kind == .unknown)
    }
}
