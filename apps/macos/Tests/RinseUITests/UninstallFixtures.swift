import Foundation

@testable import RinseContract

/// 卸载 UI 测试用的固定 JSON 夹具。
enum UninstallFixtures {
    private static func decode<Value: Decodable>(_ type: Value.Type, from json: String) -> Value {
        do {
            return try ContractCodec.decode(type, from: Data(json.utf8))
        } catch {
            fatalError("卸载夹具 JSON 非法：\(error)")
        }
    }

    private static func decodeUnversioned<Value: Decodable>(
        _ type: Value.Type,
        from json: String
    ) -> Value {
        do {
            return try ContractCodec.decodeUnversioned(type, from: Data(json.utf8))
        } catch {
            fatalError("卸载夹具 JSON 非法：\(error)")
        }
    }

    static let appJSON = """
        {
          "name": "Demo",
          "bundle_id": "com.example.demo",
          "version": "1.0",
          "path": "/Applications/Demo.app",
          "bundle_bytes": 1000,
          "source": "direct",
          "last_used_unix": 1796290805,
          "has_official_uninstaller": false,
          "has_system_extension": false
        }
        """

    static var apps: [InstalledApp] {
        let json = """
            [
              \(appJSON),
              {
                "name": "Alpha",
                "bundle_id": "com.example.alpha",
                "version": "2.0",
                "path": "/Applications/Alpha.app",
                "bundle_bytes": 3000,
                "source": "app_store",
                "last_used_unix": 1796290000,
                "has_official_uninstaller": true,
                "has_system_extension": false
              },
              {
                "name": "Zulu",
                "bundle_id": "com.example.zulu",
                "version": "3.0",
                "path": "/Applications/Zulu.app",
                "bundle_bytes": 2000,
                "source": { "homebrew_cask": { "cask_name": "zulu" } },
                "last_used_unix": 1796280000,
                "has_official_uninstaller": false,
                "has_system_extension": true
              }
            ]
            """
        return decodeUnversioned([InstalledApp].self, from: json)
    }

    static func app(for name: String, source: AppSource) -> InstalledApp {
        let sourceJSON: String =
            switch source {
            case .appStore: "\"app_store\""
            case .homebrewCask(let cask): "{\"homebrew_cask\":{\"cask_name\":\"\(cask)\"}}"
            case .direct, .unknown: "\"\(source == .direct ? "direct" : "unknown")\""
            }
        let json = """
            {"name":"\(name)","bundle_id":"com.example.\(name)","version":"1.0",
             "path":"/Applications/\(name).app","bundle_bytes":1000,"source":\(sourceJSON),
             "last_used_unix":null,"has_official_uninstaller":false,"has_system_extension":false}
            """
        return decodeUnversioned(InstalledApp.self, from: json)
    }

    static var plan: UninstallPlanReport {
        let json = """
            {
              "schema_version": 2,
              "app": \(appJSON),
              "items": [
                {
                  "id": "bundle", "path": "/Applications/Demo.app", "category": "app_bundle",
                  "bytes": 1000, "confidence": "exact", "match_reason": "应用本体",
                  "requires_admin": false, "default_checked": true
                },
                {
                  "id": "cache", "path": "/Users/alice/Library/Caches/com.example.demo",
                  "category": "caches", "bytes": 200, "confidence": "exact",
                  "match_reason": "Bundle ID", "requires_admin": false, "default_checked": true
                },
                {
                  "id": "pref", "path": "/Users/alice/Library/Preferences/com.example.demo.plist",
                  "category": "preferences", "bytes": 300, "confidence": "exact",
                  "match_reason": "Bundle ID", "requires_admin": false, "default_checked": true
                },
                {
                  "id": "agent", "path": "/Users/alice/Library/LaunchAgents/com.example.demo.plist",
                  "category": "launch_agent", "bytes": 100, "confidence": "exact",
                  "match_reason": "Bundle ID", "requires_admin": false, "default_checked": true
                },
                {
                  "id": "weak", "path": "/Users/alice/Library/Logs/Demo.log",
                  "category": "logs", "bytes": 50, "confidence": "heuristic",
                  "match_reason": "按应用名推断", "requires_admin": false, "default_checked": false
                },
                {
                  "id": "admin", "path": "/Library/LaunchDaemons/com.example.demo.plist",
                  "category": "system_launch_daemon", "bytes": 400, "confidence": "exact",
                  "match_reason": "Bundle ID", "requires_admin": true, "default_checked": true
                },
                {
                  "id": "receipt", "path": "/private/var/db/receipts/com.example.pkg.plist",
                  "category": "pkg_receipts", "bytes": 10, "confidence": "exact",
                  "match_reason": "pkg 回执", "requires_admin": true, "default_checked": true
                }
              ],
              "running_processes": [
                { "pid": 42, "name": "Demo", "bundle_id": "com.example.demo" }
              ],
              "pkg_receipt_ids": ["com.example.pkg"],
              "notes": []
            }
            """
        return decode(UninstallPlanReport.self, from: json)
    }

    static var applyReport: UninstallApplyReport {
        let json = """
            {
              "schema_version": 2,
              "batch_id": "batch-1796290805",
              "journal_path": "/Users/alice/Library/Application Support/Rinse/journals/batch-1796290805.json",
              "completed_at_unix": 1796290805,
              "trashed_count": 1, "trashed_bytes": 200,
              "skipped_count": 0, "failed_count": 0,
              "outcomes": [],
              "pending_privileged": [
                { "action": "trash_system_path", "item_id": "admin", "path": "/Library/x", "bytes": 1 }
              ],
              "user_launch_agent_plists": ["/Users/alice/Library/LaunchAgents/com.example.demo.plist"],
              "preference_domains": ["com.example.demo"]
            }
            """
        return decode(UninstallApplyReport.self, from: json)
    }

    static var emptyReport: UninstallApplyReport {
        let json = """
            {
              "schema_version": 2,
              "batch_id": "batch-1796290806",
              "journal_path": "/Users/alice/Library/Application Support/Rinse/journals/batch-1796290806.json",
              "completed_at_unix": 1796290806,
              "trashed_count": 0, "trashed_bytes": 0,
              "skipped_count": 2, "failed_count": 0,
              "outcomes": [],
              "pending_privileged": [],
              "user_launch_agent_plists": [],
              "preference_domains": []
            }
            """
        return decode(UninstallApplyReport.self, from: json)
    }

    static var recordedReport: UninstallApplyReport {
        let json = """
            {
              "schema_version": 2,
              "batch_id": "batch-1796290805",
              "journal_path": "/Users/alice/Library/Application Support/Rinse/journals/batch-1796290805.json",
              "completed_at_unix": 1796290805,
              "trashed_count": 2, "trashed_bytes": 201,
              "skipped_count": 0, "failed_count": 0,
              "outcomes": [],
              "pending_privileged": [],
              "user_launch_agent_plists": [],
              "preference_domains": ["com.example.demo"]
            }
            """
        return decode(UninstallApplyReport.self, from: json)
    }

    static var orphanReport: OrphanScanReport {
        let json = """
            {
              "schema_version": 2,
              "scanned_at_unix": 1796290805,
              "groups": [
                {
                  "id": "orphan-old", "inferred_bundle_id": "com.example.oldtool",
                  "inferred_name": "OldTool", "total_bytes": 510, "age_days": 10,
                  "items": [
                    {
                      "id": "orphan-old-cache",
                      "path": "/Users/alice/Library/Caches/com.example.oldtool",
                      "category": "caches", "bytes": 400, "confidence": "heuristic",
                      "match_reason": "旧应用缓存", "requires_admin": false, "default_checked": false
                    },
                    {
                      "id": "orphan-old-agent",
                      "path": "/Users/alice/Library/LaunchAgents/com.example.oldtool.plist",
                      "category": "launch_agent", "bytes": 10, "confidence": "heuristic",
                      "match_reason": "旧应用启动代理", "requires_admin": false, "default_checked": false
                    },
                    {
                      "id": "orphan-old-daemon",
                      "path": "/Library/LaunchDaemons/com.example.oldtool.plist",
                      "category": "system_launch_daemon", "bytes": 100, "confidence": "heuristic",
                      "match_reason": "旧应用启动项", "requires_admin": true, "default_checked": false
                    }
                  ]
                },
                {
                  "id": "orphan-archive", "inferred_bundle_id": "com.example.archive",
                  "inferred_name": "Archive", "total_bytes": 900,
                  "items": [
                    {
                      "id": "orphan-archive-support",
                      "path": "/Users/alice/Library/Application Support/Archive",
                      "category": "application_support", "bytes": 900, "confidence": "heuristic",
                      "match_reason": "目录名匹配", "requires_admin": false, "default_checked": false
                    }
                  ]
                },
                {
                  "id": "orphan-demo", "inferred_bundle_id": "com.example.demo.old",
                  "inferred_name": "DemoOld", "total_bytes": 300, "age_days": 2,
                  "items": [
                    {
                      "id": "orphan-demo-logs", "path": "/Users/alice/Library/Logs/DemoOld",
                      "category": "logs", "bytes": 300, "confidence": "heuristic",
                      "match_reason": "日志目录", "requires_admin": false, "default_checked": false
                    }
                  ]
                }
              ],
              "notes": ["请逐组核对路径后再勾选。"]
            }
            """
        return decode(OrphanScanReport.self, from: json)
    }

    static var rollbackReport: UninstallRollbackReport {
        let json = """
            {
              "schema_version": 2,
              "batch_id": "batch-1796290805",
              "completed_at_unix": 1796290810,
              "restored_count": 1, "skipped_count": 0, "failed_count": 0,
              "outcomes": [],
              "pending_privileged_restore": [
                {
                  "item_id": "admin",
                  "trashed_path": "/Users/alice/.Trash/daemon.plist",
                  "original_path": "/Library/LaunchDaemons/com.example.demo.plist"
                }
              ],
              "notes": ["已 bootout 的后台服务需重新打开应用以恢复注册。"]
            }
            """
        return decode(UninstallRollbackReport.self, from: json)
    }

    static var recordedRollbackReport: UninstallRollbackReport {
        let json = """
            {
              "schema_version": 2,
              "batch_id": "batch-1796290805",
              "completed_at_unix": 1796290811,
              "restored_count": 2, "skipped_count": 0, "failed_count": 0,
              "outcomes": [],
              "pending_privileged_restore": [],
              "notes": []
            }
            """
        return decode(UninstallRollbackReport.self, from: json)
    }
}
