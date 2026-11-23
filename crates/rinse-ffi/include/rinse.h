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
#define RINSE_ABI_VERSION 2

#ifdef __cplusplus
extern "C" {
#endif // __cplusplus

// 返回本库的 C ABI 版本（当前为 2）。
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

// 释放 [`rinse_scan_json`] / [`rinse_status_json`] / [`rinse_sample_json`] 返回的字符串。
//
// 对空指针是安全的空操作。线程安全：可以在任意线程释放。
//
// # Safety
//
// `string` 必须是空指针，或上述三个函数之一返回且尚未释放的指针。同一指针只能释放一次，
// 释放后不得再使用。不能改用 `free()`：Rust 与 C 的分配器不保证相同。
void rinse_string_free(char *string);

#ifdef __cplusplus
}  // extern "C"
#endif  // __cplusplus

#endif  /* RINSE_H */
