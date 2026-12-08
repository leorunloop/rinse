import Foundation
import Testing

@testable import RinseContract

/// 卸载只读/执行契约的 JSON 往返与未知枚举回退。
@Suite struct UninstallModelsTests {
    private let planJSON = """
        {
          "schema_version": 2,
          "app": {
            "name": "Demo",
            "bundle_id": "com.example.demo",
            "version": "1.0",
            "path": "/Applications/Demo.app",
            "bundle_bytes": 123,
            "source": { "homebrew_cask": { "cask_name": "demo" } },
            "last_used_unix": 1796290805,
            "has_official_uninstaller": true,
            "has_system_extension": false
          },
          "items": [
            {
              "id": "a", "path": "/Users/alice/Library/Caches/com.example.demo",
              "category": "caches", "bytes": 7, "confidence": "exact",
              "match_reason": "Bundle ID", "requires_admin": false, "default_checked": true
            },
            {
              "id": "b", "path": "/Users/alice/Library/Future",
              "category": "future_category", "bytes": 1, "confidence": "future_confidence",
              "match_reason": "future", "requires_admin": true, "default_checked": false
            }
          ],
          "running_processes": [
            {
              "pid": 42, "name": "Demo", "bundle_id": "com.example.demo",
              "executable_path": "/Applications/Demo.app/Contents/MacOS/Demo"
            }
          ],
          "pkg_receipt_ids": ["com.example.demo.pkg"],
          "notes": []
        }
        """

    @Test func planDecodesSourceCategoriesAndProcesses() throws {
        let plan = try ContractCodec.decode(UninstallPlanReport.self, from: Data(planJSON.utf8))
        #expect(plan.app.source == .homebrewCask(caskName: "demo"))
        #expect(plan.app.bundleID == "com.example.demo")
        #expect(plan.items.count == 2)
        #expect(plan.items[0].category == .caches)
        #expect(plan.items[0].confidence == .exact)
        #expect(plan.items[0].defaultChecked)
        #expect(plan.items[1].category == .unknown)
        #expect(plan.items[1].confidence == .unknown)
        #expect(plan.items[1].requiresAdmin)
        #expect(plan.runningProcesses[0].pid == 42)
        #expect(plan.pkgReceiptIDs == ["com.example.demo.pkg"])
    }

    @Test func orphanReportDecodesGroupsAndAge() throws {
        let json = """
            {
              "schema_version": 2,
              "scanned_at_unix": 1796290805,
              "groups": [{
                "id": "orphan-a", "inferred_bundle_id": "com.example.orphan",
                "inferred_name": "Orphan", "items": [],
                "total_bytes": 99, "age_days": 3
              }],
              "notes": ["请确认"]
            }
            """
        let report = try ContractCodec.decode(OrphanScanReport.self, from: Data(json.utf8))
        #expect(report.groups[0].inferredBundleID == "com.example.orphan")
        #expect(report.groups[0].totalBytes == 99)
        #expect(report.groups[0].ageDays == 3)
    }

    @Test func applyReportDecodesPrivilegedActionsAndUserHints() throws {
        let json = """
            {
              "schema_version": 2,
              "batch_id": "batch-1",
              "journal_path": "/Users/alice/Library/Application Support/Rinse/journals/batch-1.json",
              "completed_at_unix": 1796290805,
              "trashed_count": 1, "trashed_bytes": 7,
              "skipped_count": 0, "failed_count": 0,
              "outcomes": [],
              "pending_privileged": [
                { "action": "trash_system_path", "item_id": "a", "path": "/Library/Foo", "bytes": 7 },
                {
                  "action": "forget_pkg_receipt", "item_id": "r1",
                  "pkg_id": "com.example.demo.pkg",
                  "plist_path": "/private/var/db/receipts/com.example.demo.pkg.plist"
                }
              ],
              "user_launch_agent_plists": ["/Users/alice/Library/LaunchAgents/x.plist"],
              "preference_domains": ["com.example.demo"]
            }
            """
        let report = try ContractCodec.decode(UninstallApplyReport.self, from: Data(json.utf8))
        #expect(report.trashedCount == 1)
        #expect(report.pendingPrivileged.count == 2)
        #expect(report.userLaunchAgentPlists.count == 1)
        #expect(report.preferenceDomains == ["com.example.demo"])
        guard case .trashSystemPath(let itemID, let path, let bytes) = report.pendingPrivileged[0] else {
            Issue.record("第一个动作应是 trash_system_path")
            return
        }
        #expect(itemID == "a")
        #expect(path == "/Library/Foo")
        #expect(bytes == 7)
        guard case .forgetPkgReceipt(let rID, let pkgID, let plist) = report.pendingPrivileged[1] else {
            Issue.record("第二个动作应是 forget_pkg_receipt")
            return
        }
        #expect(rID == "r1")
        #expect(pkgID == "com.example.demo.pkg")
        #expect(plist.hasSuffix(".plist"))
    }

    @Test func applyRequestEncodesSnakeCaseIDsAndEnums() throws {
        let request = UninstallApplyRequest(
            home: "/Users/alice",
            scopeLabel: "Demo",
            items: [
                UninstallExecuteItem(
                    itemID: "item-a",
                    path: "/Users/alice/Library/Caches/com.example.demo",
                    category: .caches,
                    bytes: 7,
                    requiresAdmin: false,
                    confidence: .exact
                )
            ],
            pkgReceiptIDs: ["com.example.demo.pkg"]
        )
        let object =
            try JSONSerialization.jsonObject(
                with: ContractCodec.encode(request)
            ) as? [String: Any]
        #expect(object?["scope_label"] as? String == "Demo")
        #expect(object?["pkg_receipt_ids"] as? [String] == ["com.example.demo.pkg"])
        let items = object?["items"] as? [[String: Any]]
        #expect(items?[0]["item_id"] as? String == "item-a")
        #expect(items?[0]["category"] as? String == "caches")
        #expect(items?[0]["confidence"] as? String == "exact")
    }

    @Test func rollbackReportDecodesPendingRestoreAndNotes() throws {
        let json = """
            {
              "schema_version": 2,
              "batch_id": "batch-1",
              "completed_at_unix": 1796290805,
              "restored_count": 1, "skipped_count": 0, "failed_count": 0,
              "outcomes": [],
              "pending_privileged_restore": [{
                "item_id": "a", "trashed_path": "/Users/alice/.Trash/Foo",
                "original_path": "/Library/Foo"
              }],
              "notes": ["后台服务需重新注册"]
            }
            """
        let report = try ContractCodec.decode(UninstallRollbackReport.self, from: Data(json.utf8))
        #expect(report.pendingPrivilegedRestore[0].originalPath == "/Library/Foo")
        #expect(report.notes.count == 1)
    }

    @Test func recordPrivilegedRollbackRequestEncodesSnakeCase() throws {
        let request = RecordPrivilegedRollbackRequest(
            home: "/Users/alice",
            batchID: "batch-1",
            outcomes: [
                PrivilegedRollbackOutcomeItem(
                    itemID: "a",
                    path: "/Library/LaunchDaemons/com.example.plist",
                    trashedPath: "/Users/alice/.Trash/com.example.plist",
                    status: .restored
                )
            ]
        )
        let object =
            try JSONSerialization.jsonObject(with: ContractCodec.encode(request)) as? [String: Any]
        #expect(object?["batch_id"] as? String == "batch-1")
        let outcomes = object?["outcomes"] as? [[String: Any]]
        #expect(outcomes?[0]["item_id"] as? String == "a")
        #expect(outcomes?[0]["status"] as? String == "restored")
    }
}
