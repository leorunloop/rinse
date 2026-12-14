//! ABI 8 的重复文件查重入口。

use std::ffi::c_char;

use rinse_engine::{cancel_space_duplicates, poll_space_duplicates, start_space_duplicates};
use serde::Deserialize;

use super::{FfiError, borrow_c_str, respond, to_json};

#[derive(Debug, Deserialize)]
struct StartBody {
    session_id: String,
    #[serde(default = "default_min_bytes")]
    min_bytes: u64,
}

#[derive(Debug, Deserialize)]
struct SessionBody {
    session_id: String,
}

/// 启动重复文件查重，返回 `SpaceDuplicateSnapshot` JSON。
///
/// 请求：`{"session_id":"space-...","min_bytes":1000000}`；`min_bytes` 省略时为 1 MB。
/// 直接复用当前会话的目录树，后台执行三级漏斗。
///
/// # Safety
///
/// `request_json` 必须是空指针，或指向以 NUL 结尾、调用期间有效的 UTF-8 内存。
/// 返回值非空时必须用 `rinse_string_free` 释放。
#[unsafe(no_mangle)]
pub unsafe extern "C" fn rinse_space_duplicates_start_json(
    request_json: *const c_char,
) -> *mut c_char {
    respond("rinse_space_duplicates_start_json", || {
        let body: StartBody = parse(request_json)?;
        to_json(&start_space_duplicates(&body.session_id, body.min_bytes)?)
    })
}

/// 轮询重复文件查重，返回 `SpaceDuplicateSnapshot` JSON。
///
/// 请求：`{"session_id":"space-..."}`。
///
/// # Safety
///
/// 同 [`rinse_space_duplicates_start_json`]。
#[unsafe(no_mangle)]
pub unsafe extern "C" fn rinse_space_duplicates_poll_json(
    request_json: *const c_char,
) -> *mut c_char {
    respond("rinse_space_duplicates_poll_json", || {
        let body: SessionBody = parse(request_json)?;
        to_json(&poll_space_duplicates(&body.session_id)?)
    })
}

/// 取消重复文件查重，返回当前 `SpaceDuplicateSnapshot` JSON。
///
/// 请求：`{"session_id":"space-..."}`。
///
/// # Safety
///
/// 同 [`rinse_space_duplicates_start_json`]。
#[unsafe(no_mangle)]
pub unsafe extern "C" fn rinse_space_duplicates_cancel_json(
    request_json: *const c_char,
) -> *mut c_char {
    respond("rinse_space_duplicates_cancel_json", || {
        let body: SessionBody = parse(request_json)?;
        to_json(&cancel_space_duplicates(&body.session_id)?)
    })
}

fn parse<T: for<'de> Deserialize<'de>>(request_json: *const c_char) -> Result<T, FfiError> {
    // SAFETY: 调用契约同 `borrow_c_str`。
    let request = unsafe { borrow_c_str(request_json, "request_json") }?
        .ok_or(FfiError::NullArgument("request_json"))?;
    serde_json::from_str(request).map_err(FfiError::Request)
}

fn default_min_bytes() -> u64 {
    1_000_000
}
