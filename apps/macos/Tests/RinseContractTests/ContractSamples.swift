// 契约载荷的示例（`status` 与 `plan` 两段），只把 home 换成了虚构用户。
// 示例里带着界面没有声明的字段（`generated_at_unix`、`cores`、`volume`、`file_cache_bytes` 等），
// 所以它们同时验证了「未知字段被忽略」。

enum ContractSamples {
    static let status = """
        {
          "schema_version": 2,
          "generated_at_unix": 1795165200,
          "home": "/Users/alice",
          "cpu": {
            "user_percent": 78.8,
            "system_percent": 14.6,
            "idle_percent": 6.6,
            "nice_percent": 0.0,
            "window_ms": 1000,
            "cores": 10
          },
          "disk": {
            "total_bytes": 994610155520,
            "available_bytes": 601222766592,
            "important_available_bytes": 607769150172,
            "volume": "/"
          },
          "memory": {
            "total_bytes": 34359738368,
            "app_bytes": 19441991680,
            "wired_bytes": 3620831232,
            "compressed_bytes": 3147923456,
            "file_cache_bytes": 6509772800,
            "swap_total_bytes": 5368709120,
            "swap_used_bytes": 3725131776,
            "pressure": "normal"
          },
          "full_disk_access": "denied"
        }
        """

    static let plan = """
        {
          "schema_version": 2,
          "panel": "heavy",
          "generated_at_unix": 1795159331,
          "findings": [
            {
              "id": "user-caches-ee01a8e2cf5969bd",
              "target": "user-caches",
              "path": "/Users/alice/Library/Caches/Google",
              "kind": "cache",
              "bytes": 9699635335,
              "risk": "safe",
              "age_days": 0,
              "note": "366674 个文件"
            },
            {
              "id": "saved-state-9ae2c5f10b3d8a77",
              "target": "saved-state",
              "path": "/Users/alice/Library/Saved Application State/com.apple.Safari.savedState",
              "kind": "saved_state",
              "bytes": 8388608,
              "risk": "caution",
              "age_days": null,
              "note": "3 个文件"
            }
          ],
          "selected": [
            {
              "finding_id": "user-caches-ee01a8e2cf5969bd",
              "action": "move_to_trash",
              "risk": "safe"
            }
          ],
          "skipped": [
            {
              "path": "/Users/alice/Library/Saved Application State/com.apple.Safari.savedState",
              "reason": "无法确定变动时间，保守跳过"
            }
          ],
          "reclaimable_bytes": 9699635335,
          "dispatch": {
            "chosen_by": "user",
            "panel": "heavy",
            "min_bytes": 1048576,
            "min_age_days": 30,
            "reasons": ["用户指定档位"]
          },
          "scan": {
            "targets_scanned": 11,
            "files": 1051712,
            "dirs": 34572,
            "bytes": 38876946293,
            "elapsed_ms": 8433,
            "walker": "fast",
            "partial": false,
            "unreadable_dirs": 11,
            "warnings": [
              "user-caches：无法读取 /Users/alice/Library/Caches/CloudKit：Operation not permitted (os error 1)"
            ]
          }
        }
        """
}
