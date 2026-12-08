//! ABI 4 的软件卸载入口。C ABI 的外壳与错误处理复用父模块。

use std::ffi::c_char;

use rinse_engine::{
    RecordPrivilegedRequest, RecordPrivilegedRollbackRequest, RollbackRequest,
    UninstallApplyRequest, UninstallScanRequest,
};

use super::{FfiError, borrow_c_str, home_argument, respond, to_json};

/// 枚举第三方已安装应用，返回 `InstalledApp[]` JSON。
///
/// `home`：空指针或空字符串表示当前用户 home，否则必须是绝对路径。
///
/// 失败返回空指针。阻塞：会遍历 `/Applications` 与 `~/Applications`，应在后台队列调用。
///
/// # Safety
///
/// `home` 必须是空指针，或指向一段以 NUL 结尾、在本次调用结束前保持有效且不被修改的内存。
#[unsafe(no_mangle)]
pub unsafe extern "C" fn rinse_list_apps_json(home: *const c_char) -> *mut c_char {
    respond("rinse_list_apps_json", || {
        // SAFETY: 本函数对 `home` 的调用契约就是 `home_argument` 的要求。
        let home = unsafe { home_argument(home) }?;
        to_json(&rinse_engine::list_installed_apps(&home)?)
    })
}

/// 扫描一个 `.app` 的彻底卸载计划，返回 `UninstallPlanReport` JSON。
///
/// 请求体：`{ "home": "/Users/alice", "app_path": "/Applications/Foo.app" }`。
///
/// 失败返回空指针。阻塞：需要遍历应用关联目录，应在后台队列调用。
///
/// # Safety
///
/// `request_json` 必须是空指针，或指向一段以 NUL 结尾、在本次调用结束前保持有效且不被修改的
/// 内存。返回值非空时必须用 [`rinse_string_free`] 释放，且只释放一次。
#[unsafe(no_mangle)]
pub unsafe extern "C" fn rinse_uninstall_scan_json(request_json: *const c_char) -> *mut c_char {
    respond("rinse_uninstall_scan_json", || {
        // SAFETY: 本函数对 `request_json` 的调用契约就是 `borrow_c_str` 的要求。
        let request = unsafe { borrow_c_str(request_json, "request_json") }?
            .ok_or(FfiError::NullArgument("request_json"))?;
        let body: UninstallScanRequest =
            serde_json::from_str(request).map_err(FfiError::Request)?;
        to_json(&rinse_engine::scan_app_uninstall(
            &body.app_path,
            &body.home,
        )?)
    })
}

/// 扫描孤立残留，返回 `OrphanScanReport` JSON。
///
/// `home`：空指针或空字符串表示当前用户 home，否则必须是绝对路径。
///
/// 失败返回空指针。阻塞：会遍历用户与系统残留目录，应在后台队列调用。
///
/// # Safety
///
/// `home` 必须是空指针，或指向一段以 NUL 结尾、在本次调用结束前保持有效且不被修改的内存。
#[unsafe(no_mangle)]
pub unsafe extern "C" fn rinse_orphans_scan_json(home: *const c_char) -> *mut c_char {
    respond("rinse_orphans_scan_json", || {
        // SAFETY: 本函数对 `home` 的调用契约就是 `home_argument` 的要求。
        let home = unsafe { home_argument(home) }?;
        to_json(&rinse_engine::scan_orphan_residues(&home)?)
    })
}

/// 执行一次卸载，返回 `UninstallApplyReport` JSON。
///
/// 请求体是 `UninstallApplyRequest`。普通权限项当场移入废纸篓；系统域项不直接写盘，
/// 而是放进 `pending_privileged` 交给 Swift 一次性管理员授权执行。
///
/// 失败返回空指针。阻塞：会真实移动文件，必须后台调用。
///
/// # Safety
///
/// `request_json` 必须是空指针，或指向一段以 NUL 结尾、在本次调用结束前保持有效且不被修改的
/// 内存。返回值非空时必须用 [`rinse_string_free`] 释放，且只释放一次。
#[unsafe(no_mangle)]
pub unsafe extern "C" fn rinse_uninstall_apply_json(request_json: *const c_char) -> *mut c_char {
    respond("rinse_uninstall_apply_json", || {
        // SAFETY: 本函数对 `request_json` 的调用契约就是 `borrow_c_str` 的要求。
        let request = unsafe { borrow_c_str(request_json, "request_json") }?
            .ok_or(FfiError::NullArgument("request_json"))?;
        let body: UninstallApplyRequest =
            serde_json::from_str(request).map_err(FfiError::Request)?;
        to_json(&rinse_engine::apply_uninstall(&body)?)
    })
}

/// 合并 Swift 回报的提权结果，返回更新后的 `UninstallApplyReport` JSON。
///
/// 请求体是 `RecordPrivilegedRequest`。`batch_id` 必须对应同一份卸载 journal。
///
/// 失败返回空指针。阻塞：会写 journal，必须后台调用。
///
/// # Safety
///
/// `request_json` 必须是空指针，或指向一段以 NUL 结尾、在本次调用结束前保持有效且不被修改的
/// 内存。返回值非空时必须用 [`rinse_string_free`] 释放，且只释放一次。
#[unsafe(no_mangle)]
pub unsafe extern "C" fn rinse_uninstall_record_privileged_json(
    request_json: *const c_char,
) -> *mut c_char {
    respond("rinse_uninstall_record_privileged_json", || {
        // SAFETY: 本函数对 `request_json` 的调用契约就是 `borrow_c_str` 的要求。
        let request = unsafe { borrow_c_str(request_json, "request_json") }?
            .ok_or(FfiError::NullArgument("request_json"))?;
        let body: RecordPrivilegedRequest =
            serde_json::from_str(request).map_err(FfiError::Request)?;
        to_json(&rinse_engine::record_uninstall_privileged(&body)?)
    })
}

/// 逆序撤销一次卸载，返回 `UninstallRollbackReport` JSON。
///
/// 请求体复用 `RollbackRequest`：`{ "home": "...", "batch_id": "..." }`。
///
/// 失败返回空指针。阻塞：会真实移动文件，必须后台调用。
///
/// # Safety
///
/// `request_json` 必须是空指针，或指向一段以 NUL 结尾、在本次调用结束前保持有效且不被修改的
/// 内存。返回值非空时必须用 [`rinse_string_free`] 释放，且只释放一次。
#[unsafe(no_mangle)]
pub unsafe extern "C" fn rinse_uninstall_rollback_json(request_json: *const c_char) -> *mut c_char {
    respond("rinse_uninstall_rollback_json", || {
        // SAFETY: 本函数对 `request_json` 的调用契约就是 `borrow_c_str` 的要求。
        let request = unsafe { borrow_c_str(request_json, "request_json") }?
            .ok_or(FfiError::NullArgument("request_json"))?;
        let body: RollbackRequest = serde_json::from_str(request).map_err(FfiError::Request)?;
        to_json(&rinse_engine::rollback_uninstall(
            &body.home,
            &body.batch_id,
        )?)
    })
}

/// 合并 Swift 回报的系统域提权放回结果，返回更新后的 `UninstallRollbackReport` JSON。
///
/// 请求体是 `RecordPrivilegedRollbackRequest`。`batch_id` 必须对应同一份卸载 journal。
///
/// 失败返回空指针。阻塞：会写 journal，必须后台调用。
///
/// # Safety
///
/// `request_json` 必须是空指针，或指向一段以 NUL 结尾、在本次调用结束前保持有效且不被修改的
/// 内存。返回值非空时必须用 [`rinse_string_free`] 释放，且只释放一次。
#[unsafe(no_mangle)]
pub unsafe extern "C" fn rinse_uninstall_record_privileged_rollback_json(
    request_json: *const c_char,
) -> *mut c_char {
    respond("rinse_uninstall_record_privileged_rollback_json", || {
        // SAFETY: 本函数对 `request_json` 的调用契约就是 `borrow_c_str` 的要求。
        let request = unsafe { borrow_c_str(request_json, "request_json") }?
            .ok_or(FfiError::NullArgument("request_json"))?;
        let body: RecordPrivilegedRollbackRequest =
            serde_json::from_str(request).map_err(FfiError::Request)?;
        to_json(&rinse_engine::record_uninstall_privileged_rollback(&body)?)
    })
}
