//! ABI 10：配置持久化与清理后离线复核入口。

use std::ffi::c_char;
use std::path::PathBuf;

use rinse_core::SCHEMA_VERSION;
use rinse_engine::{
    ApplyReport, RinseConfig, current_home, load_config, review_clean, save_config,
};
use serde::Deserialize;

use super::{FfiError, borrow_c_str, respond, to_json};

#[derive(Debug, Default, Deserialize)]
struct HomeBody {
    #[serde(default)]
    home: Option<PathBuf>,
}

#[derive(Debug, Deserialize)]
struct UpdateBody {
    #[serde(default)]
    home: Option<PathBuf>,
    config: RinseConfig,
}

#[derive(Debug, Deserialize)]
struct ReviewApplyBody {
    /// 本次清理的展示范围；缺省使用「清理」。
    #[serde(default)]
    scope_label: Option<String>,
    /// 完整清理报告。
    #[serde(flatten)]
    report: ApplyReport,
}

/// 读取用户配置；`request_json` 可为空指针、`"{}"` 或 `{"home":"/Users/alice"}`。
///
/// # Safety
///
/// `request_json` 必须为空指针或指向以 NUL 结尾、调用期间有效的 UTF-8 内存。
/// 返回值必须用 `rinse_string_free` 释放。
#[unsafe(no_mangle)]
pub unsafe extern "C" fn rinse_config_get_json(request_json: *const c_char) -> *mut c_char {
    respond("rinse_config_get_json", || {
        // SAFETY: 调用方按函数文档保证指针为空或 NUL 结尾且调用期间有效。
        let request = unsafe { borrow_c_str(request_json, "request_json") }?;
        let home = request_home(request)?;
        to_json(&load_config(&home)?)
    })
}

/// 规范化并原子保存完整配置。
///
/// 请求体为 `{"home":"/Users/alice","config":{...}}`；`home` 可省略。
///
/// # Safety
///
/// `request_json` 必须指向以 NUL 结尾、调用期间有效的 UTF-8 内存；
/// 返回值必须用 `rinse_string_free` 释放。
#[unsafe(no_mangle)]
pub unsafe extern "C" fn rinse_config_update_json(request_json: *const c_char) -> *mut c_char {
    respond("rinse_config_update_json", || {
        // SAFETY: 调用方按函数文档保证指针为空或 NUL 结尾且调用期间有效。
        let request = unsafe { borrow_c_str(request_json, "request_json") }?
            .ok_or(FfiError::NullArgument("request_json"))?;
        let body: UpdateBody = serde_json::from_str(request).map_err(FfiError::Request)?;
        let home = body.home.unwrap_or_else(current_home);
        to_json(&save_config(&home, &body.config)?)
    })
}

/// 由完整清理报告生成确定性离线复核建议。
///
/// 请求体为 [`ApplyReport`] 字段，可额外带 `scope_label`。
///
/// # Safety
///
/// `request_json` 必须指向以 NUL 结尾、调用期间有效的 UTF-8 内存；
/// 返回值必须用 `rinse_string_free` 释放。
#[unsafe(no_mangle)]
pub unsafe extern "C" fn rinse_review_apply_json(request_json: *const c_char) -> *mut c_char {
    respond("rinse_review_apply_json", || {
        // SAFETY: 调用方按函数文档保证指针非空、NUL 结尾且调用期间有效。
        let request = unsafe { borrow_c_str(request_json, "request_json") }?
            .ok_or(FfiError::NullArgument("request_json"))?;
        // SwiftUI 的 `ApplyReport` 从版本化包装里解码，模型本身不带版本号；复核入口收到的
        // 仍是同一份报告，只补上内核要求的版本字段，不改变其余内容。
        let mut value: serde_json::Value =
            serde_json::from_str(request).map_err(FfiError::Request)?;
        if let Some(object) = value.as_object_mut() {
            object
                .entry("schema_version")
                .or_insert_with(|| serde_json::json!(SCHEMA_VERSION));
        }
        let body: ReviewApplyBody = serde_json::from_value(value).map_err(FfiError::Request)?;
        to_json(&review_clean(
            body.scope_label.as_deref().unwrap_or("清理"),
            &body.report,
        ))
    })
}

fn request_home(request: Option<&str>) -> Result<PathBuf, FfiError> {
    let Some(request) = request else {
        return Ok(current_home());
    };
    let body: HomeBody = serde_json::from_str(request).map_err(FfiError::Request)?;
    Ok(body.home.unwrap_or_else(current_home))
}
