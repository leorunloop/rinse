//! ABI 11：定时只读扫描产出的待处理摘要读取与忽略入口。

use std::ffi::c_char;
use std::path::PathBuf;

use rinse_engine::{current_home, dismiss_pending_plan, load_pending_plan};
use serde::Deserialize;

use super::{FfiError, borrow_c_str, respond, to_json};

#[derive(Debug, Default, Deserialize)]
struct HomeBody {
    #[serde(default)]
    home: Option<PathBuf>,
}

fn request_home(request: Option<&str>) -> Result<PathBuf, FfiError> {
    let Some(request) = request else {
        return Ok(current_home());
    };
    let body: HomeBody = serde_json::from_str(request).map_err(FfiError::Request)?;
    Ok(body.home.unwrap_or_else(current_home))
}

fn envelope(snapshot: Option<rinse_engine::PendingPlanSnapshot>) -> Result<String, FfiError> {
    to_json(&serde_json::json!({ "snapshot": snapshot }))
}

/// 读取待处理计划摘要；文件不存在时返回 `{"snapshot":null}`。
///
/// 请求可为空指针、`"{}"` 或 `{"home":"/Users/alice"}`。
///
/// # Safety
///
/// `request_json` 必须为空指针或指向以 NUL 结尾、调用期间有效的 UTF-8 内存。
/// 返回值必须用 `rinse_string_free` 释放。
#[unsafe(no_mangle)]
pub unsafe extern "C" fn rinse_pending_plan_get_json(request_json: *const c_char) -> *mut c_char {
    respond("rinse_pending_plan_get_json", || {
        // SAFETY: 调用方按函数文档保证指针为空或 NUL 结尾且调用期间有效。
        let request = unsafe { borrow_c_str(request_json, "request_json") }?;
        let home = request_home(request)?;
        envelope(load_pending_plan(&home)?)
    })
}

/// 将现有待处理摘要原子标记为已忽略并返回更新后的包装。
///
/// 请求可为空指针、`"{}"` 或 `{"home":"/Users/alice"}`。
///
/// # Safety
///
/// `request_json` 必须为空指针或指向以 NUL 结尾、调用期间有效的 UTF-8 内存。
/// 返回值必须用 `rinse_string_free` 释放。
#[unsafe(no_mangle)]
pub unsafe extern "C" fn rinse_pending_plan_dismiss_json(
    request_json: *const c_char,
) -> *mut c_char {
    respond("rinse_pending_plan_dismiss_json", || {
        // SAFETY: 调用方按函数文档保证指针为空或 NUL 结尾且调用期间有效。
        let request = unsafe { borrow_c_str(request_json, "request_json") }?;
        let home = request_home(request)?;
        envelope(dismiss_pending_plan(&home)?)
    })
}
