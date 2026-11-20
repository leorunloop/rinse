/*
 * rinse.h — Rinse 的 C ABI（M3 的 SwiftUI 壳通过它调用 Rust，不链接 Rust 类型）。
 *
 * 五个函数：
 *   uint32_t rinse_abi_version(void);
 *   char    *rinse_scan_json(const char *request_json);
 *   char    *rinse_status_json(const char *home);
 *   char    *rinse_sample_json(const char *home);
 *   void     rinse_string_free(char *s);
 *
 * 设计要点（细节见 docs/architecture.md §8）：
 *   - 跨语言边界只传 UTF-8 JSON 字符串，不传 #[repr(C)] 结构体；
 *   - 返回的字符串由 Rust 分配，只能用 rinse_string_free() 释放，**不能 free()**；
 *   - 唯一的全局可变状态是 CPU 采样器（rinse_sample_json 用），它只影响该函数的
 *     cpu 字段，不影响 rinse_status_json / rinse_scan_json。
 *
 * 版本：rinse_abi_version() 管函数签名与调用约定（当前 = 2），
 * JSON 里的 schema_version 管内容格式（当前 = 2），两者独立演进。
 */

#ifndef RINSE_H
#define RINSE_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/*
 * 返回本库的 C ABI 版本，当前为 2。
 *
 * 调用方应在启动时检查一次：版本不匹配说明链接的是别的头文件/别的库。
 * 返回值不会失败。
 *
 * 线程安全：是。
 */
uint32_t rinse_abi_version(void);

/*
 * 同步执行一次扫描 + 计划，返回 `Plan` JSON（schema_version = 2）。
 *
 * 请求 JSON（除 home 外均可省略）：
 *   {
 *     "home": "/Users/xxx",              // 必填，绝对路径；扫描只在这个目录之内
 *     "panel": "quick",                  // quick|standard|heavy|delicate|auto，默认 auto
 *     "walker": "fast",                  // fast|portable，默认 fast
 *     "max_seconds": 30                  // 整次扫描的总预算（秒），省略表示不限制
 *   }
 *
 * max_seconds 是**整次扫描**的总预算：core 的 scanner 按已用时间为每个目标递减
 * 分配剩余额度，用尽即停止后续目标并置 scan.partial = true。
 * 省略时的默认值：panel = "auto"（由 rinse-ai 规则选档）、walker = "fast"、
 * max_seconds = 不限制。
 *
 * 响应：UTF-8、以 NUL 结尾的堆字符串，内容与 `rinse plan --json` 完全一致。
 *   - panel = "auto" 时由 rinse-ai 的规则选档，dispatch.chosen_by = "auto"；
 *   - 显式面板时 dispatch.chosen_by = "user"。
 *
 * 失败（请求不是合法 JSON、home 缺失或不是绝对路径、内部错误）返回 NULL，不做部分输出。
 * 失败详情只写 stderr，不通过返回值传递（M2 需要结构化错误时再加 rinse_last_error()）。
 *
 * 阻塞：一次扫描可能跑数十秒。M3 必须在后台队列调用，不要阻塞主线程。
 * 线程安全：是（无全局可变状态；不同线程可并发调用）。
 */
char *rinse_scan_json(const char *request_json);

/*
 * 读取一次系统状态，返回 StatusReport JSON（schema_version = 2）。
 *
 * 参数 home：空指针表示用当前用户的 home（RINSE_HOME 优先，其次 $HOME），
 *            否则必须是绝对路径的 UTF-8 C 字符串。
 *
 * 响应字段（v2 口径，详见 docs/report-schema.md）：
 *   - disk：total_bytes / available_bytes（statfs 现在真写得进去的量）/
 *           important_available_bytes（含可清除空间，与 Finder 一致）/ volume；
 *   - memory：total_bytes / app_bytes / wired_bytes / compressed_bytes /
 *             file_cache_bytes / swap_total_bytes / swap_used_bytes / pressure；
 *   - full_disk_access：granted | denied | unknown；
 *   - cpu：恒为 null——本函数是**瞬时**读数，不做 tick 差分采样；未采样不等于 0%。
 *
 * 失败（home 非法、系统调用失败、内部错误）返回 NULL。
 * 返回值同样必须用 rinse_string_free() 释放。
 * 阻塞：读一次 statfs / host_statistics64 / sysctl，通常亚毫秒级，仍建议后台调用。
 */
char *rinse_status_json(const char *home);

/*
 * 读取一次系统状态，并带上 CPU 使用率（桌面端 1 Hz 轮询用）。
 *
 * 与 rinse_status_json 的唯一差别是 cpu 字段：
 *   - 第一次调用返回 "cpu": null（没有上一份 tick 基准，不能编造 0%）；
 *   - 之后每次返回「距上次调用」窗口内的使用率：
 *     { user_percent, system_percent, idle_percent, nice_percent, window_ms, cores }；
 *   - 两次调用间隔超过 3 倍窗口（默认 3 秒）视为睡眠/挂起，该次样本丢弃、cpu 为 null。
 *
 * 建议调用间隔 1 秒：macOS 的 tick 是 100 Hz/核，窗口过短量化误差会变大；
 * 窗口下限 500 ms 由平台层保证（不足时 sample 报错，cpu 保持 null）。
 *
 * 本函数不阻塞（只读 tick，不 sleep），调用方自己控制节奏。
 * 失败（home 非法、系统调用失败、内部错误）返回 NULL；返回值同样用 rinse_string_free() 释放。
 * 线程安全：是（采样器由 Mutex 保护），但并发调用会按调用顺序配对，不建议并发调用。
 */
char *rinse_sample_json(const char *home);

/*
 * 释放 rinse_scan_json() / rinse_status_json() / rinse_sample_json() 返回的字符串。
 *
 * 所有权：返回值由 Rust 分配，调用方必须在用完（解码/显示）之后调用本函数释放；
 *   对 NULL 调用是安全的空操作；同一指针只能释放一次，释放后不得再使用。
 * 不能用 free()/delete 释放：Rust 与 C 的分配器不保证相同。
 *
 * 线程安全：是（Rust 分配器线程安全），但同一指针只能释放一次。
 */
void rinse_string_free(char *s);

#ifdef __cplusplus
} /* extern "C" */
#endif

#endif /* RINSE_H */
