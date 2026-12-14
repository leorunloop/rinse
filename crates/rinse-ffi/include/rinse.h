/*
 * rinse.h — Rinse 的 C ABI。
 *
 * 本文件由 cbindgen 从 crates/rinse-ffi/src/lib.rs 生成，不要手改：
 * 改 Rust 源码里的文档注释，再跑 scripts/gen-ffi-header.sh。
 */

#ifndef RINSE_H
#define RINSE_H

#include <stdint.h>

// 本库的 C ABI 版本。
//
// 只描述导出函数的集合、签名与调用约定，与 JSON 里的 `schema_version` **独立演进**：
// 增删导出函数或改参数/返回值才递增它，JSON 内容的变化只动 `schema_version`。
//
// - `2`：新增 `rinse_sample_json`。
// - `3`：新增 `rinse_apply_json` 与 `rinse_rollback_json`（M2 写路径）。
// - `4`：新增软件卸载的列表/扫描/执行/提权回写/回滚入口。
// - `5`：新增内存诊断快照入口 `rinse_memory_drain_snapshot_json`。
// - `6`：新增空间透视的启动/轮询/取消/列表/切片/释放入口。
// - `7`：新增空间透视安全暂存入口 `rinse_space_apply_json`。
// - `8`：新增重复文件查重的启动/轮询/取消入口。
// - `9`：新增 APFS 本地快照与启发式空间诊断入口。
// - `10`：新增配置读取/保存与清理后离线复核入口。
// - `11`：新增定时只读扫描待处理摘要读取与忽略入口。
#define RINSE_ABI_VERSION 11

#ifdef __cplusplus
extern "C" {
#endif // __cplusplus

// 返回本库的 C ABI 版本（当前为 11）。
//
// 调用方应在启动时检查一次：与编译时假定的版本不一致，说明链接到了别的库或别的头文件。
//
// 不会失败。线程安全。
uint32_t rinse_abi_version(void);

// 同步执行一次扫描 + 裁定，返回 `Plan` JSON（与 `rinse plan --json` 完全一致）。
//
// 请求是一个 JSON 对象，除 `home` 外均可省略：
//
// ```json
// {
//   "home": "/Users/alice",
//   "panel": "auto",
//   "walker": "fast",
//   "max_seconds": 30
// }
// ```
//
// - `home`：必填，绝对路径；扫描只在这个目录之内；
// - `panel`：`quick` / `standard` / `heavy` / `delicate` / `auto`，默认 `auto`
//   （由规则按磁盘与内存状态选档，响应里 `dispatch.chosen_by` 为 `"auto"`，否则为 `"user"`）；
// - `walker`：`fast` / `portable`，默认 `fast`；
// - `max_seconds`：**整次扫描**的总时间预算（秒），省略表示不限制；用尽即停止后续目标，
//   响应里 `scan.partial` 为 `true`。
//
// 失败（请求不是合法 JSON、缺 `home` 或不是绝对路径、内部错误）返回空指针。
//
// 阻塞：一次扫描可能跑数十秒，必须在后台队列调用。线程安全，可并发调用。
//
// # Safety
//
// `request_json` 必须是空指针，或指向一段以 NUL 结尾、在本次调用结束前保持有效且不被
// 修改的内存。返回值非空时必须用 [`rinse_string_free`] 释放，且只释放一次。
char *rinse_scan_json(const char *request_json);

// 读取一次系统状态（磁盘 / 内存 / swap / 完全磁盘访问），返回 `StatusReport` JSON
// （与 `rinse status --json` 同一份契约）。
//
// 这是**瞬时**读数：`cpu` 恒为 `null`，表示没有采样，不是 0%。需要 CPU 用
// [`rinse_sample_json`]。
//
// `home`：空指针或空字符串表示当前用户的 home（`RINSE_HOME` 优先，其次 `$HOME`），
// 否则必须是绝对路径。
//
// 失败（`home` 非法、系统调用失败、内部错误）返回空指针。
//
// 不睡眠，通常亚毫秒返回。线程安全。
//
// # Safety
//
// `home` 必须是空指针，或指向一段以 NUL 结尾、在本次调用结束前保持有效且不被修改的内存。
// 返回值非空时必须用 [`rinse_string_free`] 释放，且只释放一次。
char *rinse_status_json(const char *home);

// 读取一次系统状态，**并带上 CPU 使用率**；给按固定节奏轮询的界面用。
//
// 与 [`rinse_status_json`] 的差别只有 `cpu` 字段：
//
// - 第一次调用为 `null`：没有上一份读数可以求差，不能编造 0%；
// - 之后每次是「距上次调用」这段窗口内的使用率；
// - 距上次调用不足 500 ms：`null`，但保留基准，下一次的窗口会相应变长；
// - 距上次调用超过 3 秒：视为睡眠或挂起，`null`，并从这一次重新开始计。
//
// 建议每 1 秒调用一次。`home` 的含义与失败时的行为同 [`rinse_status_json`]。
//
// 不睡眠，节奏由调用方控制。线程安全，但采样状态是进程内共享的：并发调用会让各自的
// 窗口互相错位，应由调用方串行化。
//
// # Safety
//
// `home` 必须是空指针，或指向一段以 NUL 结尾、在本次调用结束前保持有效且不被修改的内存。
// 返回值非空时必须用 [`rinse_string_free`] 释放，且只释放一次。
char *rinse_sample_json(const char *home);

// 执行一次一键清理：把请求里的项目逐一移入系统废纸篓，返回 `ApplyReport` JSON。
//
// 请求体（`ApplyRequest`）：
//
// ```json
// {
//   "home": "/Users/alice",
//   "scope_label": "全部",
//   "allow_caution": false,
//   "items": [
//     {
//       "finding_id": "user-caches-0123456789abcdef",
//       "path": "/Users/alice/Library/Caches/Google",
//       "bytes": 9800000000,
//       "risk": "safe",
//       "action": "move_to_trash"
//     }
//   ]
// }
// ```
//
// - `allow_caution` 为 `false` 时 `Caution` 项一律跳过；`High` 项在任何情况下都拒绝；
// - 每个文件在动手前都会重新校验（仍在 `$HOME` 内、非符号链接、同卷、非父子重复），
//   不通过只跳过该条并记原因，不中断整批；
// - journal 先落盘（`fsync`）再动文件：落盘失败则整批中止，零文件被改动。
//
// 失败返回空指针（请求非法、`home` 不健全、journal 无法落盘）。单条失败不是失败，
// 它在响应里以 `status: "failed"` 出现。
//
// 阻塞：会真实移动文件，必须在后台队列调用。不可并发调用同一个 `home`
// （两次清理同时写 journal 会互相覆盖批次记录）。
//
// # Safety
//
// `request_json` 必须是空指针，或指向一段以 NUL 结尾、在本次调用结束前保持有效且不被
// 修改的内存。返回值非空时必须用 [`rinse_string_free`] 释放，且只释放一次。
char *rinse_apply_json(const char *request_json);

// 撤销一个批次：按 journal 逆序把文件放回原路径，返回 `RollbackReport` JSON。
//
// 请求体（`RollbackRequest`）：
//
// ```json
// {
//   "home": "/Users/alice",
//   "batch_id": "batch-1796290805"
// }
// ```
//
// - `batch_id` 只允许 ASCII 字母、数字、`-`、`_`：它会拼进 journal 文件名，
//   含 `/` 或 `.` 就是路径穿越，直接拒绝；
// - 按执行顺序**逆序**放回；
// - 原路径若已被应用重建，那一项安全跳过（绝不覆盖用户的新数据）。
//
// 失败返回空指针。单条跳过/失败不是失败，在响应的 `outcomes` 里逐条说明。
//
// 阻塞：会真实移动文件，必须在后台队列调用。线程安全，但同一批次的并发撤销没有意义
// （第二次会读到已更新的 journal，全部记 `skipped`）。
//
// # Safety
//
// `request_json` 必须是空指针，或指向一段以 NUL 结尾、在本次调用结束前保持有效且不被
// 修改的内存。返回值非空时必须用 [`rinse_string_free`] 释放，且只释放一次。
char *rinse_rollback_json(const char *request_json);

// 释放任意 `rinse_*_json` 返回的字符串。
//
// 对空指针是安全的空操作。线程安全：可以在任意线程释放。
//
// # Safety
//
// `string` 必须是空指针，或某个 `rinse_*_json` 返回且尚未释放的指针。同一指针只能释放一次，
// 释放后不得再使用。不能改用 `free()`：Rust 与 C 的分配器不保证相同。
void rinse_string_free(char *string);

// 读取用户配置；`request_json` 可为空指针、`"{}"` 或 `{"home":"/Users/alice"}`。
//
// # Safety
//
// `request_json` 必须为空指针或指向以 NUL 结尾、调用期间有效的 UTF-8 内存。
// 返回值必须用 `rinse_string_free` 释放。
char *rinse_config_get_json(const char *request_json);

// 规范化并原子保存完整配置。
//
// 请求体为 `{"home":"/Users/alice","config":{...}}`；`home` 可省略。
//
// # Safety
//
// `request_json` 必须指向以 NUL 结尾、调用期间有效的 UTF-8 内存；
// 返回值必须用 `rinse_string_free` 释放。
char *rinse_config_update_json(const char *request_json);

// 由完整清理报告生成确定性离线复核建议。
//
// 请求体为 [`ApplyReport`] 字段，可额外带 `scope_label`。
//
// # Safety
//
// `request_json` 必须指向以 NUL 结尾、调用期间有效的 UTF-8 内存；
// 返回值必须用 `rinse_string_free` 释放。
char *rinse_review_apply_json(const char *request_json);

// 生成一份内存诊断快照，返回 `MemoryDrainSnapshotReport` JSON。
//
// 行为：
//
// - 若 [`rinse_sample_json`] 之前已被调用过（界面在轮询读数），复用它的进程内趋势缓冲，
//   每个分组的 `growth` 是最近 30 分钟的真实增长；
// - 否则是一次瞬时采集，此时所有 `growth` 为 `null`——没观测过就不编造斜率。
//
// 受保护的分组（系统关键进程与 Rinse 自身）始终带 `protected: true`，
// `advice.recommended_group_ids` 里绝不会出现它们。
//
// 失败返回空指针（采集失败）。阻塞：需要枚举全量进程并读取 `.app` 的 `Info.plist`，
// 应在后台队列调用。
//
// # Safety
//
// 无参数。返回值非空时必须用 [`rinse_string_free`] 释放，且只释放一次。
char *rinse_memory_drain_snapshot_json(void);

// 读取待处理计划摘要；文件不存在时返回 `{"snapshot":null}`。
//
// 请求可为空指针、`"{}"` 或 `{"home":"/Users/alice"}`。
//
// # Safety
//
// `request_json` 必须为空指针或指向以 NUL 结尾、调用期间有效的 UTF-8 内存。
// 返回值必须用 `rinse_string_free` 释放。
char *rinse_pending_plan_get_json(const char *request_json);

// 将现有待处理摘要原子标记为已忽略并返回更新后的包装。
//
// 请求可为空指针、`"{}"` 或 `{"home":"/Users/alice"}`。
//
// # Safety
//
// `request_json` 必须为空指针或指向以 NUL 结尾、调用期间有效的 UTF-8 内存。
// 返回值必须用 `rinse_string_free` 释放。
char *rinse_pending_plan_dismiss_json(const char *request_json);

// 启动重复文件查重，返回 `SpaceDuplicateSnapshot` JSON。
//
// 请求：`{"session_id":"space-...","min_bytes":1000000}`；`min_bytes` 省略时为 1 MB。
// 直接复用当前会话的目录树，后台执行三级漏斗。
//
// # Safety
//
// `request_json` 必须是空指针，或指向以 NUL 结尾、调用期间有效的 UTF-8 内存。
// 返回值非空时必须用 `rinse_string_free` 释放。
char *rinse_space_duplicates_start_json(const char *request_json);

// 轮询重复文件查重，返回 `SpaceDuplicateSnapshot` JSON。
//
// 请求：`{"session_id":"space-..."}`。
//
// # Safety
//
// 同 [`rinse_space_duplicates_start_json`]。
char *rinse_space_duplicates_poll_json(const char *request_json);

// 取消重复文件查重，返回当前 `SpaceDuplicateSnapshot` JSON。
//
// 请求：`{"session_id":"space-..."}`。
//
// # Safety
//
// 同 [`rinse_space_duplicates_start_json`]。
char *rinse_space_duplicates_cancel_json(const char *request_json);

// 启动一次空间扫描，返回 `SpaceScanStartResponse` JSON。
//
// 请求：`{"scope":{"kind":"home"}}`、`{"scope":{"kind":"full_disk"}}` 或
// `{"scope":{"kind":"custom_path","path":"/Users/alice/Downloads"}}`。
// 新扫描会自动取消并释放旧会话。
//
// 失败返回空指针。扫描在后台线程执行，本调用立即返回。
//
// # Safety
//
// `request_json` 必须是空指针，或指向以 NUL 结尾、调用期间有效的 UTF-8 内存。
// 返回值非空时必须用 `rinse_string_free` 释放。
char *rinse_space_scan_start_json(const char *request_json);

// 轮询空间扫描，返回 `SpaceScanSnapshot` JSON。
//
// 请求：`{"session_id":"space-..."}`。
//
// # Safety
//
// 同 [`rinse_space_scan_start_json`]。
char *rinse_space_scan_poll_json(const char *request_json);

// 取消空间扫描，返回当前 `SpaceScanSnapshot` JSON。
//
// # Safety
//
// 同 [`rinse_space_scan_start_json`]。
char *rinse_space_scan_cancel_json(const char *request_json);

// 查询一层子节点，返回 `SpaceChildrenPage` JSON。
//
// 请求：`{"session_id":"space-...","node_id":0,"sort":"alloc_bytes_desc","limit":200}`。
//
// # Safety
//
// 同 [`rinse_space_scan_start_json`]。
char *rinse_space_list_children_json(const char *request_json);

// 查询快捷切片，返回 `SpaceSlicePage` JSON。
//
// 请求：`{"session_id":"space-...","kind":"large_files","sort":"alloc_bytes_desc","limit":200}`。
//
// # Safety
//
// 同 [`rinse_space_scan_start_json`]。
char *rinse_space_query_slice_json(const char *request_json);

// 将勾选节点安全移入废纸篓，返回 `SpaceApplyReport` JSON。
//
// 请求：`{"session_id":"space-...","node_ids":[4,7]}`。
// 服务端会重新校验保护态、父子嵌套与云端占位，不信任客户端的勾选结果。
//
// # Safety
//
// 同 [`rinse_space_scan_start_json`]。
char *rinse_space_apply_json(const char *request_json);

// 释放空间会话，返回 `SpaceSessionFreeResponse` JSON。
//
// 请求：`{"session_id":"space-..."}`。
//
// # Safety
//
// 同 [`rinse_space_scan_start_json`]。
char *rinse_space_session_free_json(const char *request_json);

// 查询 APFS 本地快照，返回 `SpaceSnapshotReport` JSON。
//
// 请求：`{"session_id":"space-..."}`、`{"mount_point":"/"}` 或 `{}`。
//
// # Safety
//
// `request_json` 必须指向以 NUL 结尾、调用期间有效的 UTF-8 内存。
// 返回值非空时必须用 `rinse_string_free` 释放。
char *rinse_space_snapshots_json(const char *request_json);

// 查询启发式空间诊断，返回 `SpaceInsightReport` JSON。
//
// 请求：`{"session_id":"space-..."}`。
//
// # Safety
//
// 同 [`rinse_space_snapshots_json`]。
char *rinse_space_insight_json(const char *request_json);

// 枚举第三方已安装应用，返回 `InstalledApp[]` JSON。
//
// `home`：空指针或空字符串表示当前用户 home，否则必须是绝对路径。
//
// 失败返回空指针。阻塞：会遍历 `/Applications` 与 `~/Applications`，应在后台队列调用。
//
// # Safety
//
// `home` 必须是空指针，或指向一段以 NUL 结尾、在本次调用结束前保持有效且不被修改的内存。
char *rinse_list_apps_json(const char *home);

// 扫描一个 `.app` 的彻底卸载计划，返回 `UninstallPlanReport` JSON。
//
// 请求体：`{ "home": "/Users/alice", "app_path": "/Applications/Foo.app" }`。
//
// 失败返回空指针。阻塞：需要遍历应用关联目录，应在后台队列调用。
//
// # Safety
//
// `request_json` 必须是空指针，或指向一段以 NUL 结尾、在本次调用结束前保持有效且不被修改的
// 内存。返回值非空时必须用 [`rinse_string_free`] 释放，且只释放一次。
char *rinse_uninstall_scan_json(const char *request_json);

// 扫描孤立残留，返回 `OrphanScanReport` JSON。
//
// `home`：空指针或空字符串表示当前用户 home，否则必须是绝对路径。
//
// 失败返回空指针。阻塞：会遍历用户与系统残留目录，应在后台队列调用。
//
// # Safety
//
// `home` 必须是空指针，或指向一段以 NUL 结尾、在本次调用结束前保持有效且不被修改的内存。
char *rinse_orphans_scan_json(const char *home);

// 执行一次卸载，返回 `UninstallApplyReport` JSON。
//
// 请求体是 `UninstallApplyRequest`。普通权限项当场移入废纸篓；系统域项不直接写盘，
// 而是放进 `pending_privileged` 交给 Swift 一次性管理员授权执行。
//
// 失败返回空指针。阻塞：会真实移动文件，必须后台调用。
//
// # Safety
//
// `request_json` 必须是空指针，或指向一段以 NUL 结尾、在本次调用结束前保持有效且不被修改的
// 内存。返回值非空时必须用 [`rinse_string_free`] 释放，且只释放一次。
char *rinse_uninstall_apply_json(const char *request_json);

// 合并 Swift 回报的提权结果，返回更新后的 `UninstallApplyReport` JSON。
//
// 请求体是 `RecordPrivilegedRequest`。`batch_id` 必须对应同一份卸载 journal。
//
// 失败返回空指针。阻塞：会写 journal，必须后台调用。
//
// # Safety
//
// `request_json` 必须是空指针，或指向一段以 NUL 结尾、在本次调用结束前保持有效且不被修改的
// 内存。返回值非空时必须用 [`rinse_string_free`] 释放，且只释放一次。
char *rinse_uninstall_record_privileged_json(const char *request_json);

// 逆序撤销一次卸载，返回 `UninstallRollbackReport` JSON。
//
// 请求体复用 `RollbackRequest`：`{ "home": "...", "batch_id": "..." }`。
//
// 失败返回空指针。阻塞：会真实移动文件，必须后台调用。
//
// # Safety
//
// `request_json` 必须是空指针，或指向一段以 NUL 结尾、在本次调用结束前保持有效且不被修改的
// 内存。返回值非空时必须用 [`rinse_string_free`] 释放，且只释放一次。
char *rinse_uninstall_rollback_json(const char *request_json);

// 合并 Swift 回报的系统域提权放回结果，返回更新后的 `UninstallRollbackReport` JSON。
//
// 请求体是 `RecordPrivilegedRollbackRequest`。`batch_id` 必须对应同一份卸载 journal。
//
// 失败返回空指针。阻塞：会写 journal，必须后台调用。
//
// # Safety
//
// `request_json` 必须是空指针，或指向一段以 NUL 结尾、在本次调用结束前保持有效且不被修改的
// 内存。返回值非空时必须用 [`rinse_string_free`] 释放，且只释放一次。
char *rinse_uninstall_record_privileged_rollback_json(const char *request_json);

#ifdef __cplusplus
}  // extern "C"
#endif  // __cplusplus

#endif  /* RINSE_H */
