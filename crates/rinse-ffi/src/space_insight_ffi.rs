//! ABI 9 的空间快照与启发式诊断入口。
//!
//! 只读：这里没有删除快照或修改卷的 C 入口。

use std::ffi::c_char;
use std::path::PathBuf;

use rinse_engine::{get_space_insight, list_space_snapshots};
use serde::Deserialize;

use super::space_ffi::read_request;
use super::{FfiError, respond, to_json};

#[derive(Debug, Deserialize)]
struct SnapshotsBody {
    #[serde(default)]
    session_id: Option<String>,
    #[serde(default)]
    mount_point: Option<PathBuf>,
}

#[derive(Debug, Deserialize)]
struct InsightBody {
    session_id: String,
}

/// 查询 APFS 本地快照，返回 `SpaceSnapshotReport` JSON。
///
/// 请求：`{"session_id":"space-..."}`、`{"mount_point":"/"}` 或 `{}`。
///
/// # Safety
///
/// `request_json` 必须指向以 NUL 结尾、调用期间有效的 UTF-8 内存。
/// 返回值非空时必须用 `rinse_string_free` 释放。
#[unsafe(no_mangle)]
pub unsafe extern "C" fn rinse_space_snapshots_json(request_json: *const c_char) -> *mut c_char {
    respond("rinse_space_snapshots_json", || {
        let request = read_request(request_json)?;
        let body: SnapshotsBody = serde_json::from_str(request).map_err(FfiError::Request)?;
        to_json(&list_space_snapshots(
            body.session_id.as_deref(),
            body.mount_point.as_deref(),
        )?)
    })
}

/// 查询启发式空间诊断，返回 `SpaceInsightReport` JSON。
///
/// 请求：`{"session_id":"space-..."}`。
///
/// # Safety
///
/// 同 [`rinse_space_snapshots_json`]。
#[unsafe(no_mangle)]
pub unsafe extern "C" fn rinse_space_insight_json(request_json: *const c_char) -> *mut c_char {
    respond("rinse_space_insight_json", || {
        let request = read_request(request_json)?;
        let body: InsightBody = serde_json::from_str(request).map_err(FfiError::Request)?;
        to_json(&get_space_insight(&body.session_id)?)
    })
}
