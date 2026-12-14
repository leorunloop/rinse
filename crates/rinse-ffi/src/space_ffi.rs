//! ABI 7 的空间透视入口。只做 JSON 协议转换，会话、扫描与安全暂存都在 `rinse-engine`。

use std::ffi::c_char;

use rinse_engine::{
    SpaceScanScope, SpaceSliceKind, SpaceSliceQuery, SpaceSortBy, apply_space_nodes,
    cancel_space_scan, free_space_session, list_space_children, poll_space_scan, query_space_slice,
    start_space_scan,
};
use serde::Deserialize;

use super::{FfiError, borrow_c_str, respond, to_json};

#[derive(Debug, Deserialize)]
struct StartBody {
    scope: SpaceScanScope,
}

#[derive(Debug, Deserialize)]
struct SessionBody {
    session_id: String,
}

#[derive(Debug, Deserialize)]
struct ChildrenBody {
    session_id: String,
    node_id: u32,
    #[serde(default = "default_sort")]
    sort: SpaceSortBy,
    #[serde(default = "default_limit")]
    limit: u32,
}

#[derive(Debug, Deserialize)]
struct SliceBody {
    session_id: String,
    kind: SpaceSliceKind,
    #[serde(default)]
    min_alloc_bytes: Option<u64>,
    #[serde(default)]
    older_than_days: Option<u32>,
    #[serde(default = "default_sort")]
    sort: SpaceSortBy,
    #[serde(default = "default_limit")]
    limit: u32,
}

#[derive(Debug, Deserialize)]
struct ApplyBody {
    session_id: String,
    node_ids: Vec<u32>,
}

/// 启动一次空间扫描，返回 `SpaceScanStartResponse` JSON。
///
/// 请求：`{"scope":{"kind":"home"}}`、`{"scope":{"kind":"full_disk"}}` 或
/// `{"scope":{"kind":"custom_path","path":"/Users/alice/Downloads"}}`。
/// 新扫描会自动取消并释放旧会话。
///
/// 失败返回空指针。扫描在后台线程执行，本调用立即返回。
///
/// # Safety
///
/// `request_json` 必须是空指针，或指向以 NUL 结尾、调用期间有效的 UTF-8 内存。
/// 返回值非空时必须用 `rinse_string_free` 释放。
#[unsafe(no_mangle)]
pub unsafe extern "C" fn rinse_space_scan_start_json(request_json: *const c_char) -> *mut c_char {
    respond("rinse_space_scan_start_json", || {
        // SAFETY: 调用契约同 `borrow_c_str`。
        let request = unsafe { borrow_c_str(request_json, "request_json") }?
            .ok_or(FfiError::NullArgument("request_json"))?;
        let body: StartBody = serde_json::from_str(request).map_err(FfiError::Request)?;
        to_json(&start_space_scan(body.scope)?)
    })
}

/// 轮询空间扫描，返回 `SpaceScanSnapshot` JSON。
///
/// 请求：`{"session_id":"space-..."}`。
///
/// # Safety
///
/// 同 [`rinse_space_scan_start_json`]。
#[unsafe(no_mangle)]
pub unsafe extern "C" fn rinse_space_scan_poll_json(request_json: *const c_char) -> *mut c_char {
    respond("rinse_space_scan_poll_json", || {
        let body = parse_session(request_json)?;
        to_json(&poll_space_scan(&body.session_id)?)
    })
}

/// 取消空间扫描，返回当前 `SpaceScanSnapshot` JSON。
///
/// # Safety
///
/// 同 [`rinse_space_scan_start_json`]。
#[unsafe(no_mangle)]
pub unsafe extern "C" fn rinse_space_scan_cancel_json(request_json: *const c_char) -> *mut c_char {
    respond("rinse_space_scan_cancel_json", || {
        let body = parse_session(request_json)?;
        to_json(&cancel_space_scan(&body.session_id)?)
    })
}

/// 查询一层子节点，返回 `SpaceChildrenPage` JSON。
///
/// 请求：`{"session_id":"space-...","node_id":0,"sort":"alloc_bytes_desc","limit":200}`。
///
/// # Safety
///
/// 同 [`rinse_space_scan_start_json`]。
#[unsafe(no_mangle)]
pub unsafe extern "C" fn rinse_space_list_children_json(
    request_json: *const c_char,
) -> *mut c_char {
    respond("rinse_space_list_children_json", || {
        let request = read_request(request_json)?;
        let body: ChildrenBody = serde_json::from_str(request).map_err(FfiError::Request)?;
        to_json(&list_space_children(
            &body.session_id,
            body.node_id,
            body.sort,
            body.limit,
        )?)
    })
}

/// 查询快捷切片，返回 `SpaceSlicePage` JSON。
///
/// 请求：`{"session_id":"space-...","kind":"large_files","sort":"alloc_bytes_desc","limit":200}`。
///
/// # Safety
///
/// 同 [`rinse_space_scan_start_json`]。
#[unsafe(no_mangle)]
pub unsafe extern "C" fn rinse_space_query_slice_json(request_json: *const c_char) -> *mut c_char {
    respond("rinse_space_query_slice_json", || {
        let request = read_request(request_json)?;
        let body: SliceBody = serde_json::from_str(request).map_err(FfiError::Request)?;
        let query = SpaceSliceQuery {
            kind: body.kind,
            min_alloc_bytes: body.min_alloc_bytes,
            older_than_days: body.older_than_days,
            sort: body.sort,
            limit: body.limit,
        };
        to_json(&query_space_slice(&body.session_id, &query)?)
    })
}

/// 将勾选节点安全移入废纸篓，返回 `SpaceApplyReport` JSON。
///
/// 请求：`{"session_id":"space-...","node_ids":[4,7]}`。
/// 服务端会重新校验保护态、父子嵌套与云端占位，不信任客户端的勾选结果。
///
/// # Safety
///
/// 同 [`rinse_space_scan_start_json`]。
#[unsafe(no_mangle)]
pub unsafe extern "C" fn rinse_space_apply_json(request_json: *const c_char) -> *mut c_char {
    respond("rinse_space_apply_json", || {
        let request = read_request(request_json)?;
        let body: ApplyBody = serde_json::from_str(request).map_err(FfiError::Request)?;
        to_json(&apply_space_nodes(&body.session_id, &body.node_ids)?)
    })
}

/// 释放空间会话，返回 `SpaceSessionFreeResponse` JSON。
///
/// 请求：`{"session_id":"space-..."}`。
///
/// # Safety
///
/// 同 [`rinse_space_scan_start_json`]。
#[unsafe(no_mangle)]
pub unsafe extern "C" fn rinse_space_session_free_json(request_json: *const c_char) -> *mut c_char {
    respond("rinse_space_session_free_json", || {
        let body = parse_session(request_json)?;
        to_json(&free_space_session(&body.session_id)?)
    })
}

fn parse_session(request_json: *const c_char) -> Result<SessionBody, FfiError> {
    let request = read_request(request_json)?;
    serde_json::from_str(request).map_err(FfiError::Request)
}

pub(super) fn read_request<'a>(request_json: *const c_char) -> Result<&'a str, FfiError> {
    // SAFETY: 调用契约同 `borrow_c_str`。
    unsafe { borrow_c_str(request_json, "request_json") }?
        .ok_or(FfiError::NullArgument("request_json"))
}

fn default_sort() -> SpaceSortBy {
    SpaceSortBy::AllocBytesDesc
}

fn default_limit() -> u32 {
    200
}
