//! Rinse 的 C ABI：SwiftUI 壳只经由 JSON 字符串调用 Rust，不链接 Rust 类型。
//!
//! 这一层只做协议转换：把 C 字符串解析成请求、调用 `rinse-engine` 的用例、把结果序列化成
//! C 字符串。业务判断一概不在这里。
//!
//! 边界约定：
//!
//! - 跨语言只传 UTF-8 JSON 字符串，内容与 `rinse plan --json` / `rinse status --json` 完全一致；
//! - 返回的字符串由 Rust 分配，只能用 [`rinse_string_free`] 释放，不能 `free()`；
//! - 失败只用空指针表达，原因写到 stderr，不做部分输出；
//! - 同步阻塞：一次扫描可能跑数十秒，调用方必须放到后台队列；
//! - 唯一的全局状态是 [`rinse_sample_json`] 用的 CPU 采样器，它只影响该函数的 `cpu` 字段。
//!
//! `include/rinse.h` 由 cbindgen 从本文件生成（`scripts/gen-ffi-header.sh`），不要手改。

#![expect(
    unsafe_code,
    reason = "C ABI 的本质：解引用调用方给的指针、把堆字符串的所有权交出去再收回来"
)]

use std::ffi::{CStr, CString, c_char};
use std::fmt::Display;
use std::panic::{self, UnwindSafe};
use std::path::PathBuf;
use std::ptr;
use std::sync::{Mutex, PoisonError};
use std::time::Duration;

use rinse_engine::{
    ApplyRequest, EngineError, LiveSampler, PanelChoice, RollbackRequest, ScanRequest, WalkerChoice,
};
use serde::{Deserialize, Serialize};

/// 本库的 C ABI 版本。
///
/// 只描述导出函数的集合、签名与调用约定，与 JSON 里的 `schema_version` **独立演进**：
/// 增删导出函数或改参数/返回值才递增它，JSON 内容的变化只动 `schema_version`。
///
/// - `2`：新增 `rinse_sample_json`。
/// - `3`：新增 `rinse_apply_json` 与 `rinse_rollback_json`（M2 写路径）。
/// - `4`：新增软件卸载的列表/扫描/执行/提权回写/回滚入口。
/// - `5`：新增内存诊断快照入口 `rinse_memory_drain_snapshot_json`。
/// - `6`：新增空间透视的启动/轮询/取消/列表/切片/释放入口。
/// - `7`：新增空间透视安全暂存入口 `rinse_space_apply_json`。
/// - `8`：新增重复文件查重的启动/轮询/取消入口。
/// - `9`：新增 APFS 本地快照与启发式空间诊断入口。
/// - `10`：新增配置读取/保存与清理后离线复核入口。
/// - `11`：新增定时只读扫描待处理摘要读取与忽略入口。
pub const RINSE_ABI_VERSION: u32 = 11;

/// 桌面端轮询 [`rinse_sample_json`] 的预期节奏；用来识别「隔了太久」的样本。
const SAMPLE_INTERVAL: Duration = Duration::from_secs(1);

/// [`rinse_sample_json`] 的进程内采样状态。
///
/// CPU 使用率要由前后两次读数求差，C 调用方又没有句柄可以持有，所以状态只能放在这里。
static LIVE_SAMPLER: Mutex<Option<LiveSampler>> = Mutex::new(None);

/// `rinse_scan_json` 的请求体。除 `home` 外全部可省略。
#[derive(Debug, Deserialize)]
struct ScanRequestBody {
    home: PathBuf,
    #[serde(default)]
    panel: PanelChoice,
    #[serde(default)]
    walker: WalkerChoice,
    #[serde(default)]
    max_seconds: Option<u64>,
    #[serde(default)]
    target_ids: Vec<String>,
}

/// 一次调用失败的原因。只用来写 stderr；对 C 调用方一律是空指针。
#[derive(Debug, thiserror::Error)]
enum FfiError {
    #[error("{0} 为空指针")]
    NullArgument(&'static str),
    #[error("{0} 不是合法的 UTF-8")]
    NotUtf8(&'static str),
    #[error("请求 JSON 非法：{0}")]
    Request(#[source] serde_json::Error),
    #[error(transparent)]
    Engine(#[from] EngineError),
    #[error("响应序列化失败：{0}")]
    Serialize(#[source] serde_json::Error),
    #[error("响应包含 NUL 字节")]
    NulInResponse,
}

/// 返回本库的 C ABI 版本（当前为 11）。
///
/// 调用方应在启动时检查一次：与编译时假定的版本不一致，说明链接到了别的库或别的头文件。
///
/// 不会失败。线程安全。
#[unsafe(no_mangle)]
pub extern "C" fn rinse_abi_version() -> u32 {
    RINSE_ABI_VERSION
}

/// 同步执行一次扫描 + 裁定，返回 `Plan` JSON（与 `rinse plan --json` 完全一致）。
///
/// 请求是一个 JSON 对象，除 `home` 外均可省略：
///
/// ```json
/// {
///   "home": "/Users/alice",
///   "panel": "auto",
///   "walker": "fast",
///   "max_seconds": 30
/// }
/// ```
///
/// - `home`：必填，绝对路径；扫描只在这个目录之内；
/// - `panel`：`quick` / `standard` / `heavy` / `delicate` / `auto`，默认 `auto`
///   （由规则按磁盘与内存状态选档，响应里 `dispatch.chosen_by` 为 `"auto"`，否则为 `"user"`）；
/// - `walker`：`fast` / `portable`，默认 `fast`；
/// - `max_seconds`：**整次扫描**的总时间预算（秒），省略表示不限制；用尽即停止后续目标，
///   响应里 `scan.partial` 为 `true`。
///
/// 失败（请求不是合法 JSON、缺 `home` 或不是绝对路径、内部错误）返回空指针。
///
/// 阻塞：一次扫描可能跑数十秒，必须在后台队列调用。线程安全，可并发调用。
///
/// # Safety
///
/// `request_json` 必须是空指针，或指向一段以 NUL 结尾、在本次调用结束前保持有效且不被
/// 修改的内存。返回值非空时必须用 [`rinse_string_free`] 释放，且只释放一次。
#[unsafe(no_mangle)]
pub unsafe extern "C" fn rinse_scan_json(request_json: *const c_char) -> *mut c_char {
    respond("rinse_scan_json", || {
        // SAFETY: 本函数对 `request_json` 的调用契约就是 `borrow_c_str` 的要求。
        let request = unsafe { borrow_c_str(request_json, "request_json") }?
            .ok_or(FfiError::NullArgument("request_json"))?;
        scan_json(request)
    })
}

/// 读取一次系统状态（磁盘 / 内存 / swap / 完全磁盘访问），返回 `StatusReport` JSON
/// （与 `rinse status --json` 同一份契约）。
///
/// 这是**瞬时**读数：`cpu` 恒为 `null`，表示没有采样，不是 0%。需要 CPU 用
/// [`rinse_sample_json`]。
///
/// `home`：空指针或空字符串表示当前用户的 home（`RINSE_HOME` 优先，其次 `$HOME`），
/// 否则必须是绝对路径。
///
/// 失败（`home` 非法、系统调用失败、内部错误）返回空指针。
///
/// 不睡眠，通常亚毫秒返回。线程安全。
///
/// # Safety
///
/// `home` 必须是空指针，或指向一段以 NUL 结尾、在本次调用结束前保持有效且不被修改的内存。
/// 返回值非空时必须用 [`rinse_string_free`] 释放，且只释放一次。
#[unsafe(no_mangle)]
pub unsafe extern "C" fn rinse_status_json(home: *const c_char) -> *mut c_char {
    respond("rinse_status_json", || {
        // SAFETY: 本函数对 `home` 的调用契约就是 `home_argument` 的要求。
        let home = unsafe { home_argument(home) }?;
        to_json(&rinse_engine::status(&home)?)
    })
}

/// 读取一次系统状态，**并带上 CPU 使用率**；给按固定节奏轮询的界面用。
///
/// 与 [`rinse_status_json`] 的差别只有 `cpu` 字段：
///
/// - 第一次调用为 `null`：没有上一份读数可以求差，不能编造 0%；
/// - 之后每次是「距上次调用」这段窗口内的使用率；
/// - 距上次调用不足 500 ms：`null`，但保留基准，下一次的窗口会相应变长；
/// - 距上次调用超过 3 秒：视为睡眠或挂起，`null`，并从这一次重新开始计。
///
/// 建议每 1 秒调用一次。`home` 的含义与失败时的行为同 [`rinse_status_json`]。
///
/// 不睡眠，节奏由调用方控制。线程安全，但采样状态是进程内共享的：并发调用会让各自的
/// 窗口互相错位，应由调用方串行化。
///
/// # Safety
///
/// `home` 必须是空指针，或指向一段以 NUL 结尾、在本次调用结束前保持有效且不被修改的内存。
/// 返回值非空时必须用 [`rinse_string_free`] 释放，且只释放一次。
#[unsafe(no_mangle)]
pub unsafe extern "C" fn rinse_sample_json(home: *const c_char) -> *mut c_char {
    const ENTRY: &str = "rinse_sample_json";
    respond(ENTRY, || {
        // SAFETY: 本函数对 `home` 的调用契约就是 `home_argument` 的要求。
        let home = unsafe { home_argument(home) }?;
        // 之前的调用若在持锁时 panic，采样器里也只是一份旧读数，照常使用即可。
        let mut sampler = LIVE_SAMPLER.lock().unwrap_or_else(PoisonError::into_inner);
        let sample = sampler
            .get_or_insert_with(|| LiveSampler::new(SAMPLE_INTERVAL))
            .sample(&home)?;
        drop(sampler);
        if let Some(err) = &sample.cpu_error {
            log_failure(
                ENTRY,
                &format_args!("CPU 采样失败，本次 cpu 为 null：{err}"),
            );
        }
        to_json(&sample.report)
    })
}

/// 执行一次一键清理：把请求里的项目逐一移入系统废纸篓，返回 `ApplyReport` JSON。
///
/// 请求体（`ApplyRequest`）：
///
/// ```json
/// {
///   "home": "/Users/alice",
///   "scope_label": "全部",
///   "allow_caution": false,
///   "items": [
///     {
///       "finding_id": "user-caches-0123456789abcdef",
///       "path": "/Users/alice/Library/Caches/Google",
///       "bytes": 9800000000,
///       "risk": "safe",
///       "action": "move_to_trash"
///     }
///   ]
/// }
/// ```
///
/// - `allow_caution` 为 `false` 时 `Caution` 项一律跳过；`High` 项在任何情况下都拒绝；
/// - 每个文件在动手前都会重新校验（仍在 `$HOME` 内、非符号链接、同卷、非父子重复），
///   不通过只跳过该条并记原因，不中断整批；
/// - journal 先落盘（`fsync`）再动文件：落盘失败则整批中止，零文件被改动。
///
/// 失败返回空指针（请求非法、`home` 不健全、journal 无法落盘）。单条失败不是失败，
/// 它在响应里以 `status: "failed"` 出现。
///
/// 阻塞：会真实移动文件，必须在后台队列调用。不可并发调用同一个 `home`
/// （两次清理同时写 journal 会互相覆盖批次记录）。
///
/// # Safety
///
/// `request_json` 必须是空指针，或指向一段以 NUL 结尾、在本次调用结束前保持有效且不被
/// 修改的内存。返回值非空时必须用 [`rinse_string_free`] 释放，且只释放一次。
#[unsafe(no_mangle)]
pub unsafe extern "C" fn rinse_apply_json(request_json: *const c_char) -> *mut c_char {
    respond("rinse_apply_json", || {
        // SAFETY: 本函数对 `request_json` 的调用契约就是 `borrow_c_str` 的要求。
        let request = unsafe { borrow_c_str(request_json, "request_json") }?
            .ok_or(FfiError::NullArgument("request_json"))?;
        let body: ApplyRequest = serde_json::from_str(request).map_err(FfiError::Request)?;
        to_json(&rinse_engine::apply_plan_items(&body)?)
    })
}

/// 撤销一个批次：按 journal 逆序把文件放回原路径，返回 `RollbackReport` JSON。
///
/// 请求体（`RollbackRequest`）：
///
/// ```json
/// {
///   "home": "/Users/alice",
///   "batch_id": "batch-1796290805"
/// }
/// ```
///
/// - `batch_id` 只允许 ASCII 字母、数字、`-`、`_`：它会拼进 journal 文件名，
///   含 `/` 或 `.` 就是路径穿越，直接拒绝；
/// - 按执行顺序**逆序**放回；
/// - 原路径若已被应用重建，那一项安全跳过（绝不覆盖用户的新数据）。
///
/// 失败返回空指针。单条跳过/失败不是失败，在响应的 `outcomes` 里逐条说明。
///
/// 阻塞：会真实移动文件，必须在后台队列调用。线程安全，但同一批次的并发撤销没有意义
/// （第二次会读到已更新的 journal，全部记 `skipped`）。
///
/// # Safety
///
/// `request_json` 必须是空指针，或指向一段以 NUL 结尾、在本次调用结束前保持有效且不被
/// 修改的内存。返回值非空时必须用 [`rinse_string_free`] 释放，且只释放一次。
#[unsafe(no_mangle)]
pub unsafe extern "C" fn rinse_rollback_json(request_json: *const c_char) -> *mut c_char {
    respond("rinse_rollback_json", || {
        // SAFETY: 本函数对 `request_json` 的调用契约就是 `borrow_c_str` 的要求。
        let request = unsafe { borrow_c_str(request_json, "request_json") }?
            .ok_or(FfiError::NullArgument("request_json"))?;
        let body: RollbackRequest = serde_json::from_str(request).map_err(FfiError::Request)?;
        to_json(&rinse_engine::rollback_batch(&body)?)
    })
}

/// 释放任意 `rinse_*_json` 返回的字符串。
///
/// 对空指针是安全的空操作。线程安全：可以在任意线程释放。
///
/// # Safety
///
/// `string` 必须是空指针，或某个 `rinse_*_json` 返回且尚未释放的指针。同一指针只能释放一次，
/// 释放后不得再使用。不能改用 `free()`：Rust 与 C 的分配器不保证相同。
#[unsafe(no_mangle)]
pub unsafe extern "C" fn rinse_string_free(string: *mut c_char) {
    if string.is_null() {
        return;
    }
    // SAFETY: 调用契约保证 `string` 来自 `CString::into_raw`（见 `respond`）且只释放这一次。
    drop(unsafe { CString::from_raw(string) });
}

/// 请求文本 → `Plan` JSON。
fn scan_json(request_json: &str) -> Result<String, FfiError> {
    let body: ScanRequestBody = serde_json::from_str(request_json).map_err(FfiError::Request)?;
    let request = ScanRequest {
        home: body.home,
        panel: body.panel,
        walker: body.walker,
        max_seconds: body.max_seconds,
        // 进度行是给终端看的；库的调用方没有地方显示它。
        progress: false,
        target_ids: body.target_ids,
    };
    to_json(&rinse_engine::plan_scan(&request)?)
}

fn to_json<T: Serialize>(value: &T) -> Result<String, FfiError> {
    serde_json::to_string(value).map_err(FfiError::Serialize)
}

/// 所有返回 JSON 的入口共用的外壳：拦截 panic，把成功结果交成 C 字符串，
/// 失败则写 stderr 并返回空指针。
fn respond(
    entry: &str,
    work: impl FnOnce() -> Result<String, FfiError> + UnwindSafe,
) -> *mut c_char {
    // panic 不能跨过 C 边界（那是未定义行为），必须在这一层接住。
    let Ok(outcome) = panic::catch_unwind(work) else {
        log_failure(entry, &"内部 panic，已在本层拦截");
        return ptr::null_mut();
    };
    let c_string = outcome.and_then(|json| CString::new(json).map_err(|_| FfiError::NulInResponse));
    match c_string {
        // 所有权交给调用方；与 `rinse_string_free` 里的 `CString::from_raw` 配对。
        Ok(c_string) => c_string.into_raw(),
        Err(err) => {
            log_failure(entry, &err);
            ptr::null_mut()
        }
    }
}

/// 解析可选的 `home` 参数：空指针或空字符串表示当前用户的 home。
///
/// # Safety
///
/// 同 [`borrow_c_str`]。
pub(crate) unsafe fn home_argument(home: *const c_char) -> Result<PathBuf, FfiError> {
    // SAFETY: 本函数的调用契约与 `borrow_c_str` 相同。
    match unsafe { borrow_c_str(home, "home") }? {
        None | Some("") => Ok(rinse_engine::current_home()),
        Some(path) => Ok(PathBuf::from(path)),
    }
}

/// 把调用方给的 C 字符串借成 `&str`；空指针返回 `Ok(None)`。
///
/// `argument` 是参数名，只用于错误文案。
///
/// # Safety
///
/// `pointer` 必须是空指针，或指向一段以 NUL 结尾、在 `'a` 期间保持有效且不被修改的内存。
unsafe fn borrow_c_str<'a>(
    pointer: *const c_char,
    argument: &'static str,
) -> Result<Option<&'a str>, FfiError> {
    if pointer.is_null() {
        return Ok(None);
    }
    // SAFETY: 非空时，本函数的调用契约保证它指向有效的、以 NUL 结尾的内存。
    let c_str = unsafe { CStr::from_ptr(pointer) };
    c_str
        .to_str()
        .map(Some)
        .map_err(|_| FfiError::NotUtf8(argument))
}

/// 把失败原因写到 stderr：C 调用方只拿得到空指针，这是它唯一的诊断通道。
#[expect(
    clippy::print_stderr,
    reason = "C ABI 约定失败只返回空指针，原因写 stderr（见各导出函数的文档）"
)]
fn log_failure(entry: &str, detail: &dyn Display) {
    eprintln!("rinse-ffi: {entry}：{detail}");
}

mod config_ffi;
mod memory_ffi;
mod pending_plan_ffi;
mod space_duplicates_ffi;
mod space_ffi;
mod space_insight_ffi;
mod uninstall_ffi;

pub use config_ffi::*;
pub use memory_ffi::*;
pub use pending_plan_ffi::*;
pub use space_duplicates_ffi::*;
pub use space_ffi::*;
pub use space_insight_ffi::*;
pub use uninstall_ffi::*;
